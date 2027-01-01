"""Offline PR5 diagnostic contracts. No SDK, network, CI trigger or product changes.

Run: python3 -B -m unittest discover -s tooling/ci -p 'test_pr5_*.py' -v
Set PR5_DIAGNOSTIC_SAMPLES to a fresh output directory to keep small test receipts.
"""
import csv
import json
import os
import signal
import subprocess
import sys
import tempfile
import unittest
from contextlib import chdir
from functools import partial
from pathlib import Path
from unittest.mock import patch
from uuid import UUID

import pr5_flutter_base_head_triage as triage
import pr5_flutter_special as special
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
        self.assertEqual((rec['status'], rec['exit'], rec['termination_returncode'], rec['diagnostic_status']),
                         ('TIMEOUT', None, -signal.SIGKILL, 'INCOMPLETE'))
        term = rec['termination']
        self.assertEqual((term['signal'], term['sent'], term['reaped']), ('SIGKILL', True, True))
        self.assertEqual((rec['pgid'], rec['sid']), (rec['pid'], rec['pid']))
        for key in ('log_bytes', 'jsonl_bytes'):
            self.assertEqual(term['before'][key], rec[key])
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
        self.assertEqual((cmd['status'], cmd['diagnostic_status']), ('SUCCESS', 'INCOMPLETE'))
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
        with patch.multiple(triage, RAW=self.raw, APP=self.raw, limit=lambda name, part: 1,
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
        self.assertEqual(cmd['diagnostic_status'], 'INCOMPLETE')

    def test_V17_framework_timeout_is_a_closed_failure_not_a_killed_process(self):
        target = special.plan('base')['workspace'][0]
        for label, message, expected in [
                ('framework', 'TimeoutException after 0:10:00.000000: Test timed out after 10 minutes.', 'FRAMEWORK_TIMEOUT'),
                ('application', 'TimeoutException after 0:10:00.000000: application deadline', 'FAIL')]:
            items = events([target])
            items[3]['test']['name'] = special.WORKSPACE
            items[-2]['result'], items[-1]['success'] = 'error', False
            items.insert(-2, dict(type='error', testID=0, error=message))
            path = self.raw / (label + '.jsonl')
            source = f'open({path.name!r},"w").write({jsonl(items)!r});raise SystemExit(1)'
            (_, rows, stats), cmd = self.execute(label, source, report=([target], {}))
            self.assertEqual((cmd['status'], cmd['exit'], cmd['timed_out'], cmd['diagnostic_status']),
                             ('FAILED', 1, False, 'COMPLETE'))
            self.assertNotIn('termination_returncode', cmd)
            row, = rows
            self.assertEqual((row['status'], row['first'], row['errors'], row['end']), ('FAIL', message, [5], 6))
            self.assertEqual(special.outcome('base', 'workspace', cmd, rows, stats, path), expected)

    def test_V18_measure_keeps_three_distinct_processes_and_both_environments(self):
        # Replace only external setup and Flutter; run the actual scheduler, writer and parser.
        child = f'''import json, os, signal, sys
from pathlib import Path
path = Path(sys.argv[1].removeprefix('json:'))
items = {events([TARGET])!r}
items[0]['pid'] = os.getpid()
if path.stem == 'repeat1':
    items = items[:-2]
path.write_text(''.join(json.dumps(e) + '\\n' for e in items))
print(path.stem, os.getpid(), flush=True)
if path.stem == 'repeat2':
    signal.raise_signal(signal.SIGTERM)
'''
        inv = dict(targets=[TARGET], plan={TARGET: [TARGET]}, files={TARGET: HASH})
        for side, bound in [('base', 4400), ('head', 1500)]:
            part = f'repeat-{side}-1'
            raw = self.raw / part
            meta = fixture_meta(part)
            env = dict(PART=part, RUN_KEY=KEY, GITHUB_SHA=TOOL, PAIR_ID=meta['pair_id'], DSH_TEST_FONT_DIR='/fonts')
            with chdir(self.raw), patch.multiple(
                    triage, PART=part, ENV=env, RAW=raw, APP=self.raw, TEST=[sys.executable, '-B', '-c', child],
                    verify_sdk=lambda: set(), setup=lambda _: None, inventory=lambda *_: inv, selection=lambda _: {TARGET},
                    environment=partial(triage.environment, app=self.raw, raw=raw),
                    host_environment=lambda: (meta['host'], 'Flutter 3.50.1'), output=lambda *_: '',
                    git=lambda repo, ref: TOOL if repo == triage.TOOL else triage.PINS[side][ref != 'HEAD'],
                    digest=lambda p: triage.LOCK if str(p).endswith('pubspec.lock') else HASH):
                with self.assertRaisesRegex(ValueError, 'incomplete test coverage'):
                    triage.measure()
            recorded = triage.load(raw / 'environment.json')
            self.assertEqual({k: recorded[k] for k in meta}, meta)
            self.assertEqual(triage.load(raw / 'result.json')['attempts'], ['repeat1', 'repeat2', 'repeat3'])
            hashes = set()
            for name, rc, status in [('repeat1', 0, 'SUCCESS'), ('repeat2', -signal.SIGTERM, 'FAILED'),
                                     ('repeat3', 0, 'SUCCESS')]:
                cmd = triage.load(raw / (name + '-command.json'))
                stats = triage.load(raw / (name + '-stats.json'))
                path, log = raw / (name + '.jsonl'), raw / (name + '.log')
                self.assertEqual(cmd['argv'][-2:], [f'json:{path}', TARGET])
                self.assertEqual((raw / (name + '-targets.txt')).read_text(), TARGET + '\n')
                self.assertEqual((cmd['timeout'], cmd['exit'], cmd['status'], cmd['timed_out']), (bound, rc, status, False))
                self.assertNotIn('termination_returncode', cmd)
                self.assertEqual(json.loads(path.read_text().splitlines()[0])['pid'], cmd['pid'])
                self.assertEqual(log.read_text(), f"{name} {cmd['pid']}\n")
                self.assertEqual((cmd['jsonl_sha256'], cmd['log_sha256']), (digest(path), digest(log)))
                hashes.add(stats['sha256'])
                self.assertEqual(stats, parse(path, [TARGET], inv['plan'], rc)[1])
                complete = name == 'repeat3'
                self.assertEqual(cmd['diagnostic_status'], 'COMPLETE' if complete else 'INCOMPLETE')
                self.assertIs(cmd['jsonl_complete'], complete)
                self.assertEqual(stats['counts'], {'PASS' if complete else 'INCOMPLETE': 1})
                sample(part + '-' + name, dict(command=cmd, stats=stats, log=log.read_text(), stream=path.read_text()))
            self.assertEqual(len(hashes), 3)
            sample(part + '-environment', recorded)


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
        receipt(raw, name, [*triage.TEST, 'json:' + str(path), *wanted], triage.limit(name, part), code=int(bad), stats=stats)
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
                       SDK_OUTCOME='success', DOWNLOAD_OUTCOME='success', PRIMARY_OUTCOME='success', REPEAT_OUTCOME='success')
            if label == 'sdk-unverified':
                env['SDK_OUTCOME'] = 'failure'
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
            self.executions = triage.load(report / 'execution.json')
            self.observations = [json.loads(line) for line in (report / 'observations.jsonl').read_text().splitlines()]
            self.markdown = (report / '诊断初报.md').read_text()
            replayed = sorted(self.executions)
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

    def timeout_compare(self, label, stream, *, change=None, corrupt_log=False, bad_index=False, post=lambda *_: None):
        # Use the real reporter/accounting format. Only the Flutter inputs are synthetic;
        # the same compare CLI, archive checks and normal sibling repeats run end to end.
        def mutate(part, raw):
            if part != 'repeat-base-0':
                return
            path = raw / 'repeat1.jsonl'
            receipt_path = raw / 'repeat1-command.json'
            cmd = triage.load(receipt_path)
            cmd.update(status='TIMEOUT', timed_out=True, exit=None, termination_returncode=-9,
                       ended_at='2026-01-01T00:28:20Z', jsonl_complete=False)
            if stream is None:
                self.assertEqual(path.resolve(), raw.resolve() / 'repeat1.jsonl')
                path.unlink()  # only the temporary fixture
                del cmd['jsonl_bytes'], cmd['jsonl_sha256']
                cmd.update(report_error='FileNotFoundError: repeat1.jsonl')
            else:
                path.write_text(stream)
                exit_code = (change or {}).get('exit')
                _, stats = parse(path, [FAIL], INV['plan'], exit_code)
                save(raw / 'repeat1-stats.json', stats)
                cmd.update(describe(path, 'jsonl'), incomplete_tests=stats['incomplete_tests'],
                           jsonl_complete=stats['stream_complete'])
            cmd.update(change or {})
            save(receipt_path, cmd)
            if corrupt_log:
                log = raw / 'repeat1.log'
                log.write_bytes(b'X' * cmd['log_bytes'])  # same size; only the command SHA differs
            if bad_index:
                save(raw / 'repeat1-goldens.json', {})
            sample(label + '-input', dict(command=cmd, stream=stream, log=(raw / 'repeat1.log').read_text()))

        data = self.compare(label, mutate, post=post)
        self.assertEqual(data['status'], 'INCOMPLETE_EVIDENCE')
        self.assertEqual(data['pr_verdict'], 'NOT_EVALUATED')
        self.assertEqual(data['all_observed_failures']['unresolved'], 1)
        rows = [r for r in self.observations if r['part'] == 'repeat-base-0']
        sample(label + '-replay', dict(rows=rows, execution=self.executions.get('repeat-base-0/repeat1'),
                                       markdown=self.markdown))
        partial = [r for r in rows if r['attempt'] == 'repeat1']
        self.assertNotIn('PASS', [r['status'] for r in partial])
        return data, partial

    def test_V16_A_timeout_replays_partial_events(self):
        items = events([FAIL])[:-1] + [dict(type='testStart', test=dict(id=1, suiteID=0, name='unfinished'))]
        data, rows = self.timeout_compare('V16-A', jsonl(items))
        self.assertEqual([r['status'] for r in rows], ['INCOMPLETE', 'INCOMPLETE'])
        info, = data['timeouts']
        self.assertEqual((info['part'], info['command'], info['partial_event_count'], info['observation_count']),
                         ('repeat-base-0', 'repeat1', len(items), 2))
        self.assertEqual(info['incomplete_tests'], ['unfinished'])
        self.assertEqual(info['argv'][-1], FAIL)
        for text in ('TIMEOUT', 'unfinished', 'repeat1-command.json', 'repeat1.jsonl', 'repeat1.log'):
            self.assertIn(text, self.markdown)
        self.assertFalse(self.executions['repeat-base-0/repeat1']['evidence_complete'])

    def test_V16_B_closed_failure_is_observed_not_attributed(self):
        items = events([FAIL])[:-1]
        items[-1]['result'] = 'failure'
        items.insert(-1, dict(type='error', testID=0, error='observed before timeout'))
        data, rows = self.timeout_compare('V16-B', jsonl(items))
        row, = rows
        self.assertEqual((row['status'], row['first'], row['errors']), ('FAIL', 'observed before timeout', [5]))
        self.assertEqual(data['all_observed_failures']['HEAD_REGRESSION'], 0)
        self.assertEqual(data['timeouts'][0]['incomplete_tests'], [])

    def test_V16_C_unfinished_even_with_error(self):
        items = events([FAIL])[:-2] + [dict(type='error', testID=0, error='pending')]
        data, rows = self.timeout_compare('V16-C', jsonl(items))
        row, = rows
        self.assertEqual((row['status'], row['end']), ('INCOMPLETE', 0))
        self.assertEqual(row['event'], 'repeat1.jsonl:L4')
        self.assertEqual(data['timeouts'][0]['incomplete_tests'], ['case ' + FAIL])

    def test_V16_D_missing_jsonl_is_blocked(self):
        data, rows = self.timeout_compare('V16-D', None)
        self.assertFalse(rows)
        self.assertNotIn('repeat-base-0/repeat1', self.executions)
        self.assertTrue(any('repeat1.jsonl' in p['reason'] for p in data['problems']))
        self.assertIsNone(data['timeouts'][0]['partial_event_count'])

    def test_V16_E_wrong_log_sha_is_blocked(self):
        data, rows = self.timeout_compare('V16-E', jsonl(events([FAIL])[:-1]), corrupt_log=True)
        self.assertFalse(rows)
        self.assertTrue(any('damaged log' in p['reason'] for p in data['problems']))
        self.assertIsNone(data['timeouts'][0]['partial_event_count'])

    def test_V16_F_timeout_preserves_both_siblings(self):
        self.timeout_compare('V16-F', jsonl(events([FAIL])[:-2]))
        self.assertEqual(len(self.executions), 22)
        for name in ('repeat2', 'repeat3'):
            self.assertTrue(self.executions['repeat-base-0/' + name]['evidence_complete'])
            self.assertEqual([r['status'] for r in self.observations if r['part'] == 'repeat-base-0'
                              and r['attempt'] == name], ['PASS'])

    def test_V16_G_done_and_zero_termination_are_not_a_pass(self):
        _, rows = self.timeout_compare('V16-G', jsonl(events([FAIL])), change={'termination_returncode': 0})
        self.assertEqual([r['status'] for r in rows], ['INCOMPLETE'])
        stats = self.executions['repeat-base-0/repeat1']
        self.assertEqual(stats['done'], [True])
        self.assertIsNone(stats['exit'])
        self.assertFalse(stats['stream_complete'])
        self.assertNotIn('PASS', stats['counts'])

    def test_V16_H_bad_middle_and_tail_keep_valid_events(self):
        items = events([FAIL])[:-1]
        items[-1]['result'] = 'failure'
        stream = jsonl(items[:-1]) + '{bad}\n' + jsonl(items[-1:]) + '{"type":'
        data, rows = self.timeout_compare('V16-H', stream)
        self.assertEqual([(r['end'], r['status']) for r in rows], [(6, 'FAIL')])
        self.assertEqual(data['timeouts'][0]['partial_event_count'], len(items))
        problems = self.executions['repeat-base-0/repeat1']['problems']
        self.assertEqual(sum('invalid JSONL' in p for p in problems), 2)

    def test_V16_archive_damage_rejects_only_the_affected_repeat(self):
        def corrupt(root):
            (root / 'inputs' / f'{KEY}-raw-repeat-base-0/repeat1.jsonl').write_text('damaged')
        data, rows = self.timeout_compare('V16-archive', jsonl(events([FAIL])), post=corrupt)
        self.assertFalse(rows)
        self.assertIsNone(data['timeouts'][0]['partial_event_count'])
        self.assertNotIn('repeat-base-0/repeat1', self.executions)
        self.assertEqual(len(self.executions), 21)
        self.assertTrue(any(p['step'] == 'archive' and 'repeat1.jsonl' in p['reason'] for p in data['problems']))

    def test_V16_primary_timeout_preserves_hidden_and_failed_tests(self):
        def mutate(part, raw):
            if part != 'primary-base-0':
                return
            targets = triage.load(raw / 'inventory.json')['targets']
            items = events(targets)[:-1]
            items[4 + targets.index(FAIL) * 3]['result'] = 'failure'
            items.extend([dict(type='testStart', test=dict(id=99, suiteID=0, name='hidden case')),
                          dict(type='testDone', testID=99, skipped=False, hidden=True, result='success')])
            path = raw / 'primary.jsonl'
            path.write_text(jsonl(items))
            _, stats = parse(path, targets, INV['plan'], None)
            save(raw / 'primary-stats.json', stats)
            cmd = triage.load(raw / 'primary-command.json')
            cmd['argv'][6] = f'json:/runner/raw/{part}/primary.jsonl'
            cmd.update(status='TIMEOUT', timed_out=True, exit=None, termination_returncode=-9,
                       ended_at='2026-01-01T01:20:00Z', jsonl_complete=False, **describe(path, 'jsonl'))
            save(raw / 'primary-command.json', cmd)
        data = self.compare('V16-primary', mutate)
        self.assertEqual(data['primary_counts']['base']['FAIL'], 1)
        self.assertEqual(data['timeouts'][0]['command'], 'primary')
        self.assertTrue(any('failure missing from isolated reruns' in p['reason'] for p in data['problems']))
        partial = [r for r in self.observations if r['part'] == 'primary-base-0' and r['attempt'] == 'primary']
        self.assertTrue(any(r['hidden'] and r['status'] == 'INCOMPLETE' for r in partial))
        self.assertFalse(any(r['status'] == 'PASS' for r in partial))

    def test_V16_rejects_malformed_or_disguised_receipts(self):
        for change in [dict(timed_out=False), dict(exit=0), dict(status='FAILED'), dict(timeout=600),
                       dict(started_at='2026-01-02T00:00:00Z'), dict(ended_at='2026-01-01T00:28:20'),
                       dict(argv=[*triage.TEST, 'json:/wrong/repeat1.jsonl', FAIL]),
                       dict(argv=[*triage.TEST, 'json:/runner/raw/repeat-base-0/repeat1.jsonl', TARGET]),
                       dict(jsonl_bytes=1), dict(jsonl_sha256=HASH), dict(log_bytes=1),
                       dict(diagnostic_status='COMPLETE'), dict(termination=dict(signal='SIGKILL', sent=True, reaped=False)),
                       dict(termination_returncode=False), dict(timed_out=False, exit=0, status='SUCCESS'),
                       dict(timed_out=False, exit=1, status='FAILED')]:
            with self.subTest(change=change):
                items = events([FAIL])
                if change.get('exit') == 1:
                    items[-2]['result'], items[-1]['success'] = 'failure', False
                label = 'invalid-timeout-' + fingerprint(change)[:8]
                _, rows = self.timeout_compare(label, jsonl(items), change=change)
                self.assertFalse(rows)
                self.assertNotIn('repeat-base-0/repeat1', self.executions)

    def test_V16_missing_golden_index_cannot_erase_timeout_observations(self):
        data, rows = self.timeout_compare('V16-index', jsonl(events([FAIL])[:-2]), bad_index=True)
        self.assertEqual([r['status'] for r in rows], ['INCOMPLETE'])
        self.assertTrue(any('missing Golden index' in p['reason'] for p in data['problems']))

    def test_V19_compare_rejects_truncation_and_abnormal_exit_without_timeout(self):
        for label, stream, rc in [('cut', jsonl(events([FAIL])[:-1]) + '{"type":', 0),
                                  ('abnormal', jsonl(events([FAIL])), 17)]:
            def mutate(part, raw):
                if part != 'repeat-base-0':
                    return
                path = raw / 'repeat1.jsonl'
                path.write_text(stream)
                _, stats = parse(path, [FAIL], INV['plan'], rc)
                save(raw / 'repeat1-stats.json', stats)
                receipt(raw, 'repeat1', [*triage.TEST, f'json:{path}', FAIL], 2200, code=rc, stats=stats)
            data = self.compare(label, mutate)
            self.assertEqual((data['status'], data['timeouts']), ('INCOMPLETE_EVIDENCE', []))
            stats = self.executions['repeat-base-0/repeat1']
            self.assertEqual((stats['exit'], stats['counts']), (rc, {'INCOMPLETE': 1}))
            row, = [r for r in self.observations if r['part'] == 'repeat-base-0' and r['attempt'] == 'repeat1']
            self.assertEqual((row['raw'], row['status'], row['end']), ('success', 'INCOMPLETE', 5))
            if label == 'cut':
                self.assertIn('invalid JSONL at 6', stats['problems'][0])

    def test_V20_compare_binds_shard_one_limits_and_subject_even_with_new_digest(self):
        def change_pin(part, raw):
            if part == 'repeat-head-1':
                meta = fixture_meta(part)
                meta['source']['commit'] = triage.PINS['base'][0]
                meta['source_sha256'] = fingerprint(meta['source'])
                save(raw / 'environment.json', meta)
        with patch(__name__ + '.FAIL', next(f for f in FILES if OWNER[f] == 1)):
            self.compare('shard-one', complete=True)
            data = self.compare('wrong-pin', change_pin)
            self.assertTrue(any(p['step'] == 'environment' and 'wrong subject' in p['reason'] for p in data['problems']))

    def test_V06_missing_repeat1_command(self):
        def remove(part, raw):
            if part == 'repeat-base-0':
                path = raw / 'repeat1-command.json'
                self.assertEqual(path.resolve(), raw.resolve() / 'repeat1-command.json')
                path.unlink()  # temporary fixture only; absent even from the signed member list
        data = self.compare('V06', remove)
        self.assertTrue(any(p.get('command') == 'repeat1' and p['job'] == 'repeat' and p['side'] == 'base'
                            and p['shard'] == 0 and p['step'] == 'measure' for p in data['problems']))

    def test_unverified_sdk_blocks_attribution(self):
        data = self.compare('sdk-unverified')
        self.assertIn({'step': 'SDK_OUTCOME', 'reason': 'failure'}, data['problems'])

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
            receipt(raw, 'repeat1', [*triage.TEST, 'json:' + str(path), FAIL], 2200, stats=stats)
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
