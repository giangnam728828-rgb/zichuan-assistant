"""Offline PR5 diagnostic contracts. No SDK, network, CI trigger or product changes.

Run: python3 -B -m unittest discover -s tooling/ci -p 'test_pr5_*.py' -v
Set PR5_DIAGNOSTIC_SAMPLES to a fresh output directory to keep small test receipts.
"""
import csv
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from uuid import UUID

import pr5_flutter_base_head_triage as triage
from pr5_flutter_command import describe, run, save
from pr5_flutter_events import digest, parse
from pr5_flutter_pairing import fingerprint, paired_shards

SAMPLES = os.getenv('PR5_DIAGNOSTIC_SAMPLES')
TARGET = 'test/one_test.dart'


def sample(name, value):
    if SAMPLES:
        save(Path(SAMPLES) / (name + '.json'), value)


def events(targets):
    data = [dict(type='start'), dict(type='allSuites', count=len(targets))]
    for i, f in enumerate(targets):
        data += [dict(type='suite', suite=dict(id=i, path=f, platform='vm')),
                 dict(type='testStart', test=dict(id=i, suiteID=i, name='case ' + f)),
                 dict(type='testDone', testID=i, skipped=False, hidden=False,
                      result='success')]
    return data + [dict(type='done', success=True)]


def jsonl(items):
    return ''.join(json.dumps(e) + '\n' for e in items)


class CommandTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.raw = Path(tmp.name)

    def execute(self, name, source, **kw):
        args = [sys.executable, '-B', '-c', source]
        result = run(self.raw, self.raw, name, args, **kw)
        rec = triage.load(self.raw / (name + '-command.json'))
        self.assertEqual(rec['argv'], args)
        self.assertLessEqual(rec['started_at'], rec['ended_at'])
        log = self.raw / (name + '.log')
        self.assertEqual((rec['log_bytes'], rec['log_sha256']), (log.stat().st_size, digest(log)))
        sample(name, dict(receipt=rec, log=log.read_text()))
        return result, rec

    def test_V01_success(self):
        code, rec = self.execute('V01', 'print("hello")')
        self.assertEqual((code, rec['status'], rec['exit'], rec['timed_out']), (0, 'SUCCESS', 0, False))

    def test_V02_failure(self):
        code, rec = self.execute('V02', 'import sys; print("problem",file=sys.stderr); sys.exit(17)')
        self.assertEqual((code, rec['status'], rec['exit'], rec['timed_out']), (17, 'FAILED', 17, False))

    def test_V03_timeout(self):
        code, rec = self.execute('V03', 'import time; time.sleep(30)', timeout=0.3)
        self.assertEqual((code, rec['status'], rec['timed_out'], rec['timeout']), (None, 'TIMEOUT', True, 0.3))

    def test_V04_timeout_partial_stream_and_log(self):
        fragment = jsonl(events([TARGET])[:-2]) + '{"type":"testD'
        source = (f'import time;open("V04.jsonl","w").write({fragment!r});'
                  'print("partial", flush=True);time.sleep(30)')
        (_, rows, stats), rec = self.execute('V04', source, timeout=1, report=([TARGET], {TARGET: [TARGET]}))
        self.assertEqual((self.raw / 'V04.log').read_bytes(), b'partial\n')
        self.assertEqual((self.raw / 'V04.jsonl').read_text(), fragment)
        self.assertTrue(rec['timed_out'])
        self.assertFalse(rec['jsonl_complete'])
        self.assertEqual(rec['jsonl_sha256'], digest(self.raw / 'V04.jsonl'))
        self.assertEqual(rec['incomplete_tests'], ['case ' + TARGET])
        self.assertEqual(rows[0]['status'], 'INCOMPLETE')
        self.assertNotIn('PASS', stats['counts'])
        sample('V04-partial', dict(original=fragment, rows=rows, stats=stats))

    def test_V04_partial_planner_stdout(self):
        code, rec = self.execute('split', 'import time;print("target",flush=True);time.sleep(30)',
                                 split=True, timeout=1)
        self.assertIsNone(code)
        self.assertEqual((self.raw / 'split.txt').read_bytes(), b'target\n')
        self.assertEqual(rec['stdout_bytes'], 7)

    def test_V05_no_done_even_with_exit_zero(self):
        fragment = jsonl(events([TARGET])[:-1])
        (_, rows, stats), cmd = self.execute('V05', f'open("V05.jsonl","w").write({fragment!r})',
                                             report=([TARGET], {TARGET: [TARGET]}))
        self.assertEqual(cmd['exit'], 0)
        self.assertFalse(cmd['jsonl_complete'])
        self.assertNotIn('PASS', stats['counts'])
        self.assertEqual(rows[0]['status'], 'INCOMPLETE')

    def test_V03_invocation_preserves_partial_stats_and_images_index(self):
        # Exercise the actual invocation boundary with an SDK-independent Python writer.
        child = ('import sys,time; path=sys.argv[1].removeprefix("json:");'
                 f'open(path,"w").write({jsonl(events([TARGET])[:-2])!r});'
                 'print("partial reporter",flush=True);time.sleep(30)')
        previous = Path.cwd()
        self.addCleanup(os.chdir, previous)
        os.chdir(self.raw)
        with patch.multiple(triage, RAW=self.raw, APP=self.raw, limit=lambda _: 1,
                            TEST=[sys.executable, '-B', '-c', child]):
            issues = triage.invocation('repeat1', [TARGET], {TARGET: [TARGET]}, None)
        cmd = triage.load(self.raw / 'repeat1-command.json')
        stats = triage.load(self.raw / 'repeat1-stats.json')
        self.assertTrue(issues and cmd['timed_out'])
        self.assertEqual(cmd['incomplete_tests'], ['case ' + TARGET])
        self.assertFalse(stats['evidence_complete'])
        self.assertEqual(stats['counts'], {'INCOMPLETE': 1})
        self.assertEqual(triage.load(self.raw / 'repeat1-goldens.json'), [])
        sample('V03-invocation', dict(cmd=cmd, stats=stats, issues=issues))

    def test_launch_error_and_no_report(self):
        cmd, _, health = run(self.raw, self.raw, 'spawn', ['./not-a-command'], report=([TARGET], {}))
        self.assertIsNone(health)
        self.assertEqual(cmd, triage.load(self.raw / 'spawn-command.json'))
        self.assertEqual((cmd['exit'], cmd['status'], cmd['jsonl_complete']), (None, 'ERROR', False))


# Isolated synthetic archives exercise the actual compare CLI and digest checks, not a mock collector.
KEY = 'pr5-123-1'
TOOL = '9' * 40
HASH = 'a' * 64
FILES = sorted(f for shard in triage.FOCUSED for f in shard)
INV = dict(plan={f: [f] for f in FILES}, files=dict.fromkeys(FILES, HASH), weights=dict.fromkeys(FILES, 1),
           counts=dict(files=len(FILES), solo=len(FILES), bundles=0, shards=4))
OWNER = paired_shards(dict.fromkeys(triage.PINS, INV))['base']
FAIL = next(f for f in FILES if OWNER[f] == 0)


def fixture_meta(part):
    from pr5_flutter_pairing import PACKAGES
    phase, side, n = part.split('-')
    font = '/fonts/NotoSansCJK.ttc'
    host = dict(os=['ubuntu', '24.04'], arch='x86_64', cpu_model='fixture', image='ubuntu24', image_version='1',
                kernel='linux-' + phase + n, locale=['C.UTF-8', 'C.UTF-8'], locale_dump='C.UTF-8', timezone='Asia/Shanghai',
                fonts={font: HASH}, matched=font, packages=dict.fromkeys(PACKAGES, 'fixture'),
                flutter=dict(frameworkVersion='3.50.1', frameworkRevision='a', engineRevision='b',
                             dartSdkVersion='3.14.0', channel='stable'),
                dart='Dart SDK version: 3.14.0', java='version "21.0"', python='Python 3.12')
    commit, tree = triage.PINS[side]
    source = dict(commit=commit, tree=tree, lock=triage.LOCK, planner=HASH, helper=HASH)
    return dict(part=part, side=side, shard=int(n), tool=TOOL, run=KEY, font_dir='/fonts', host=host,
                pair_id=str(UUID(int=int(n) + (10 if phase == 'primary' else 20))),
                host_sha256=fingerprint(host), source=source, source_sha256=fingerprint(source))


def receipt(raw, name, args, timeout, stdout=None, code=0, stats=None):
    log = raw / (name + '.log')
    log.write_text('synthetic test fixture\n')
    cmd = dict(argv=args, started_at='2026-01-01T00:00:00Z', ended_at='2026-01-01T00:00:01Z', timeout=timeout,
               exit=code, status='FAILED' if code else 'SUCCESS', timed_out=False, **describe(log, 'log'))
    if stdout is not None:
        out = raw / (name + '.txt')
        out.write_text(''.join(t + '\n' for t in stdout))
        cmd.update(describe(out, 'stdout'))
    if stats:
        cmd.update(jsonl_complete=stats['stream_complete'], incomplete_tests=stats['incomplete_tests'],
                   **describe(raw / (name + '.jsonl'), 'jsonl'))
    save(raw / (name + '-command.json'), cmd)


def fixture(root, part, index, mutate):
    raw = root / 'inputs' / f'{KEY}-raw-{part}'
    raw.mkdir(parents=True)
    phase, side, number = part.split('-')
    targets = [f for f in FILES if OWNER[f] == int(number)]
    save(raw / 'environment.json', fixture_meta(part))
    save(raw / 'inventory.json', dict(INV, targets=targets))
    for name, (args, split, limit) in triage.SETUP.items():
        receipt(raw, name, args, limit, FILES if split else None)
    if phase == 'primary':
        required = dict(primary=targets, focused=triage.FOCUSED[int(number)])
        if number == '0':
            save(raw / 'sources.json', {'lib/example.dart': triage.PINS[side][1]})
    else:
        chosen = [FAIL] if FAIL in targets else []
        save(raw / 'selection.json', dict(union=[FAIL], chosen=chosen))
        required = {k: chosen for k in triage.ATTEMPTS[1:4]} if chosen else {}
    failed = set()
    for name, wanted in required.items():
        # This fixture can produce HEAD_REGRESSION only if every receipt is complete.
        bad = side == 'head' and FAIL in wanted
        items = events(wanted)
        for i, f in enumerate(wanted):
            if bad and f == FAIL:
                items[4 + 3*i]['result'] = 'failure'
                items[-1]['success'] = False
        path = raw / (name + '.jsonl')
        path.write_text(jsonl(items))
        _, stats = parse(path, wanted, INV['plan'], int(bad))
        (raw / (name + '-targets.txt')).write_text(''.join(t + '\n' for t in wanted))
        save(raw / (name + '-stats.json'), stats)
        save(raw / (name + '-goldens.json'), [])
        receipt(raw, name, [*triage.TEST, 'json:' + str(path), *wanted], triage.limit(name), code=int(bad), stats=stats)
        if phase == 'primary' and bad:
            failed.add(FAIL)
            receipt(raw, name + '-failed', ['python3', 'tool/bundle_tests.py', '--failed', str(path)], 120, [FAIL])
    result = dict(failed=sorted(failed), problems=[], attempts=list(required))
    save(raw / 'result.json', result)
    mutate(part, raw)
    rec = dict(part=part, run=KEY, tool=TOOL, id=str(index), sha256=HASH, failed=result['failed'], problems=[],
               files={p.name: digest(p) for p in raw.iterdir()})
    save(root / 'inputs' / f'{KEY}-index-{part}' / 'receipt.json', rec)


class CompareTest(unittest.TestCase):
    def compare(self, label, mutate=lambda *_: None, complete=False, post=lambda *_: None):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for i, part in enumerate(triage.parts('primary') + triage.parts('repeat')):
                fixture(root, part, i + 1, mutate)
            post(root)
            env = dict(os.environ, GITHUB_SHA=TOOL, RUN_KEY=KEY, GITHUB_RUN_ID='123', GITHUB_RUN_ATTEMPT='1',
                       DOWNLOAD_OUTCOME='success', PRIMARY_OUTCOME='success', REPEAT_OUTCOME='success')
            for k in ('PART', 'GITHUB_STEP_SUMMARY'):
                env.pop(k, None)
            cli = subprocess.run([sys.executable, '-B', triage.__file__, 'compare'], cwd=root, env=env,
                                 capture_output=True, text=True, timeout=30)
            self.assertEqual(cli.returncode, 0 if complete else 2, cli.stdout + cli.stderr)
            self.assertFalse(cli.stderr)
            self.assertNotIn('Traceback', cli.stdout)
            report = root / 'report'
            data = triage.load(report / 'base-head-summary.json')
            self.assertIs(data['evidence_complete'], complete, data['problems'])
            self.assertIs(data['attribution_blocked'], not complete)
            self.assertEqual(data['problems'], triage.load(report / 'incomplete-evidence.json'))
            self.assertTrue(data['primary_counts']['head']['FAIL'])
            replayed = sorted(triage.load(report / 'execution.json'))
            self.assertIn('primary-head-3/primary', replayed)
            if label == 'missing-primary':
                self.assertIn('repeat-base-0/repeat1', replayed)
            if label == 'V06':
                self.assertNotIn('repeat-base-0/repeat1', replayed)
                self.assertIn('repeat-base-0/repeat2', replayed)
                self.assertIn('repeat-base-0/repeat3', replayed)
            with (report / 'failures.csv').open(encoding='utf-8-sig') as stream:
                failures = list(csv.DictReader(stream))
            self.assertEqual(len(failures), 1)
            self.assertEqual(data['all_observed_failures']['HEAD_REGRESSION'], int(complete))
            if not complete:
                self.assertIn(failures[0]['category'], ('', 'ENV_MISMATCH'))
                self.assertTrue(data['problems'])
            sample(label, dict(fixture=True, exit=cli.returncode, stdout=cli.stdout, summary=data, failures=failures, replayed=replayed))
            if label in ('V11', 'V12', 'V13', 'unavailable'):
                sample(label + '-environment', {k: v for k, v in triage.load(report / 'environment.json').items()
                                               if k.startswith('primary-') and k.endswith('-0')})
            return data

    def test_V06_missing_repeat1_command(self):
        def remove(part, raw):
            if part == 'repeat-base-0':
                path = raw / 'repeat1-command.json'
                self.assertEqual(path.resolve(), raw.resolve() / 'repeat1-command.json')
                path.unlink()  # temporary fixture only; absent even from the signed member list
        data = self.compare('V06', remove)
        self.assertTrue(any(p.get('command') == 'repeat1' and p['job'] == 'repeat' and p['side'] == 'base'
                            and p['shard'] == 0 and p['step'] == 'measure' for p in data['problems']))

    def test_V11_same_host_pairs_but_different_workers_between_jobs(self):
        data = self.compare('V11', complete=True)
        self.assertEqual(len(data['host_pairs']), 8)
        self.assertTrue(all(p['status'] == 'MATCH' for p in data['host_pairs'].values()))

    def change(self, label, field, value, complete=False):
        def edit(part, raw):
            if part == 'primary-head-0':
                meta = fixture_meta(part)
                scope = 'source' if field == 'planner' else 'host'
                if field == 'pair_id':
                    meta[field] = value
                else:
                    meta[scope][field] = value
                    meta[scope + '_sha256'] = fingerprint(meta[scope])
                save(raw / 'environment.json', meta)
        return self.compare(label, edit, complete)['host_pairs']['primary-0']

    def test_V12_kernel_and_wrong_job(self):
        self.assertEqual(self.change('V12', 'kernel', 'other')['status'], 'ENV_MISMATCH')
        self.assertEqual(self.change('job', 'pair_id', str(UUID(int=99)))['differences'], ['pair_id'])

    def test_V12_missing_key_field(self):
        p = self.change('unavailable', 'kernel', 'unavailable')
        self.assertIn('kernel', p['missing']['head'])
        self.assertEqual(p['status'], 'INSUFFICIENT_EVIDENCE')
        self.assertEqual(self.change('missing', 'packages', {})['status'], 'INSUFFICIENT_EVIDENCE')

    def test_V13_source_change_does_not_contaminate_host(self):
        p = self.change('V13', 'planner', 'b' * 64, True)
        self.assertTrue(p['source_different'])
        self.assertEqual(p['differences'], [])

    def test_V13_changed_bundle_boundaries_keep_actual_members_paired(self):
        other = dict(INV, plan={'X': FILES[:3], 'Y': FILES[3:]})
        owners = paired_shards(dict(base=INV, head=other))
        for target, group in other['plan'].items():
            self.assertEqual({owners['base'][f] for f in group}, {owners['head'][target]})

    def test_V14_damaged_missing_or_contradictory_data(self):
        for label, filename, content in [('V14', 'repeat1-command.json', '{broken'),
                                         ('empty', 'repeat2-command.json', '{}'),
                                         ('badstats', 'repeat3-stats.json', '[]'),
                                         ('badmeta', 'environment.json', 'null'),
                                         ('badinv', 'inventory.json', '{}'),
                                         ('badjsonl', 'repeat1.jsonl', '[]'),
                                         ('badresult', 'result.json', 'null')]:
            with self.subTest(label=label):
                def mutate(part, raw):
                    if part == 'repeat-base-0':
                        (raw / filename).write_text(content)
                self.compare(label, mutate)

    def test_V14_missing_case_in_otherwise_closed_repeat(self):
        def change(part, raw):
            if part != 'repeat-base-0':
                return
            stream = events([FAIL])
            stream[3]['test']['name'] = 'different case'
            path = raw / 'repeat1.jsonl'
            path.write_text(jsonl(stream))
            _, stats = parse(path, [FAIL], INV['plan'], 0)
            self.assertTrue(stats['evidence_complete'])
            save(raw / 'repeat1-stats.json', stats)
            receipt(raw, 'repeat1', [*triage.TEST, 'json:' + str(path), FAIL], 1700, stats=stats)
        data = self.compare('wrong-case', change)
        self.assertTrue(any(e['step'] == 'repeat coverage' for e in data['problems']))

    def test_V14_missing_primary_receipt_keeps_other_repeat_evidence(self):
        def bad_index(root):
            (root / 'inputs' / f'{KEY}-index-primary-base-1' / 'receipt.json').write_text('{}')
        self.compare('missing-primary', post=bad_index)

    def test_V14_no_inputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            cli = subprocess.run([sys.executable, '-B', triage.__file__, 'compare'], cwd=tmp,
                                 env={}, capture_output=True, text=True, timeout=30)
            self.assertEqual(cli.returncode, 2, cli.stderr)
            data = triage.load(Path(tmp) / 'report/base-head-summary.json')
            self.assertFalse(data['evidence_complete'])
            self.assertTrue(data['problems'])
            self.assertNotIn('Traceback', cli.stderr)

    def test_V14_missing_index_or_corruption_after_receipt(self):
        for kind, file in [('index', 'receipt.json'), ('raw', 'repeat1-command.json'), ('raw', 'repeat3.log')]:
            with self.subTest(file=file):
                def break_archive(root):
                    (root / 'inputs' / f'{KEY}-{kind}-repeat-base-0' / file).write_text('damaged')
                self.compare('corrupt-' + file, post=break_archive)


if __name__ == '__main__':
    unittest.main(verbosity=2)
