"""DIAG-003. Run only in the dedicated paired job, never in product discovery."""
import os
import re
import sys
import traceback
from contextlib import contextmanager
from pathlib import Path

import pr5_flutter_base_head_triage as triage
import pr5_flutter_sdk as sdk
from pr5_flutter_command import run, save, verify_record
from pr5_flutter_events import check, digest, strict_json
from pr5_flutter_pairing import pair_status

ROOT = Path.cwd()
OUT = ROOT / 'special'
SDK_TESTS = {
    # Both pinned trees have identical files. One test per controls-inputs entry.
    'controls': ('test/plugins/view/plugin_controls_parity_test.dart', 46),
    'icons': ('test/plugins/native/native_icons_test.dart', 4),
    'styles': ('test/plugins/view/plugin_view_styles_model_test.dart', 11),
}
REGRESSION = 'a first ready read after disk restoration completes does not hang'
WORKSPACE = ('a new conversation with no workspace selected '
             'lists that never arrive still let the conversation start')
PROBE = 'PR5 first ready read after observed disk restoration'
CONTROL = 'PR5 framework timeout control'
TEMPLATES = {'ready': 'pr5_ready_probe.dart', 'control': 'pr5_framework_timeout.dart'}
# The real testWidgets deadline is ten minutes. Leave time for build and teardown.
BOUNDS = {'workspace': 840, 'control': 180, 'ready': 180, 'regression': 180}


def plan(side):
    commands = {k: (file, []) for k, (file, _) in SDK_TESTS.items()}
    if side == 'head':
        commands['regression'] = ('test/collab/collab_session_book_test.dart', ['--plain-name', REGRESSION])
    commands['ready'] = ('test/pr5_diag_ready_test.dart', [f'--dart-define=DIAG_SIDE={side}'])
    commands['control'] = ('test/pr5_diag_control_test.dart', [])
    commands['workspace'] = ('test/workspace/workspace_flows_test.dart', ['--plain-name', WORKSPACE])
    return commands


def pins():
    for side, (commit, tree) in triage.PINS.items():
        repo = ROOT / side
        check((triage.git(repo, 'HEAD'), triage.git(repo, 'HEAD^{tree}')) == (commit, tree), f'{side} pin')
        check(digest(repo / 'app/pubspec.lock') == triage.LOCK, f'{side} lock')
        check(not triage.output('git', 'status', '--porcelain', '--untracked-files=no', '--',
                                'app/lib', 'app/test', 'app/assets', 'app/pubspec.*', cwd=repo),
              f'{side} tracked inputs changed')


def prepare():
    pins()
    # Two additional SDK consumers in the formal inventory launch Node. One
    # of them would otherwise mark itself skipped on ENOENT.
    node = triage.output('node', '--version', cwd=ROOT)
    check(node.startswith('v'), 'Node unavailable for SDK parity')
    save(OUT / 'node.json', {'version': node})
    manifest = sdk.prepare(ROOT)
    path = OUT / 'sdk-manifest.json'
    save(path, manifest)
    sha = digest(path)
    if os.environ.get('PHASE') in ('primary', 'repeat'):
        check(sha == os.environ['EXPECTED_SDK'], 'SDK differs from preflight')
    if 'GITHUB_OUTPUT' in os.environ:
        with open(os.environ['GITHUB_OUTPUT'], 'a') as out:
            print('manifest=' + sha, file=out)
    triage.summary('Both immutable subjects verified; SDK manifest SHA-256: ' + sha)


@contextmanager
def temporary_test(app, raw, name, target):
    if name not in TEMPLATES:
        yield
        return
    path = app / target
    check(path.parent.resolve() == app.resolve() / 'test' and path.name == f'pr5_diag_{name}_test.dart',
          'invalid temporary test destination')
    source = Path(__file__).with_name(TEMPLATES[name]).read_bytes()
    (raw / TEMPLATES[name]).write_bytes(source)
    with path.open('xb') as stream:
        try:
            stream.write(source)
            stream.close()
            yield
        finally:
            # Only unlink the exclusive file created above, never an existing product test.
            check(path.resolve() == app.resolve() / target and not path.is_symlink(), 'temporary path changed')
            path.unlink()


def outcome(side, name, cmd, rows, health, events):
    if not health or not cmd['jsonl_complete'] or not health['evidence_complete'] or cmd['timed_out']:
        return 'INCOMPLETE'
    if any(r['hidden'] or r['load'] or r['status'] not in ('PASS', 'FAIL') for r in rows):
        return 'INCOMPLETE'
    if name in SDK_TESTS:
        if len(rows) != SDK_TESTS[name][1] or len({r['title'] for r in rows}) != len(rows):
            return 'INCOMPLETE'
        return 'PASS' if cmd['exit'] == 0 else 'FAIL'
    title = {'ready': PROBE, 'control': CONTROL, 'regression': 'Notifier ' + REGRESSION,
             'workspace': WORKSPACE}[name]
    if len(rows) != 1 or rows[0]['title'] != title:
        return 'INCOMPLETE'
    row = rows[0]
    if name == 'control' or name == 'workspace' and row['status'] == 'FAIL':
        # The negative control must *really fail* in the framework. A killed
        # process or a TimeoutException from application code is not proof.
        if (cmd['exit'] == 1 and row['raw'] == 'error' and len(row['errors']) == 1
                and row['begin'] < row['errors'][0] < row['end']
                and re.match(r'^TimeoutException after [0-9:.]+: Test timed out after ', row['first'] or '')):
            return 'FRAMEWORK_TIMEOUT'
        return 'UNEXPECTED_CONTROL' if name == 'control' else 'FAIL'
    if row['status'] != 'PASS' or cmd['exit'] != 0:
        return 'FAIL'
    if name == 'ready':
        expected = 'TIMEOUT_REPRODUCED' if side == 'base' else 'COMPLETED'
        marker = f'PR5_READY_PROBE side={side} restored=true result={expected} limit_ms=5000'
        prints = [(i, e) for i, line in enumerate(events.read_text().splitlines(), 1)
                  if (e := strict_json(line))['type'] == 'print' and 'PR5_READY_PROBE' in e['message']]
        if len(prints) != 1:
            return 'INCOMPLETE'
        i, event = prints[0]
        if not (row['begin'] < i < row['end'] and event['testID'] == row['id'] and event['message'].strip() == marker):
            return 'INCOMPLETE'
        return expected
    return 'PASS'


def execute(side, app, raw, name, target, options):
    events = raw / (name + '.jsonl')
    args = ['flutter', 'test', target, *options, '--reporter', 'expanded', '--no-pub',
            '--file-reporter', f'json:{events}']
    bound = BOUNDS.get(name, 300)
    with temporary_test(app, raw, name, target):
        cmd, rows, health = run(raw, app, name, args, split=True, timeout=bound, report=([target], {}))
    save(raw / (name + '-stats.json'), dict(health=health, observations=rows))
    if health is not None:
        verify_record(raw, name, cmd, args, bound, split=True)
    result = outcome(side, name, cmd, rows, health, events)
    triage.summary(f'{side}/{name}: {result}, exit={cmd["exit"]}, process={cmd["status"]}')
    return result


def ready_for_formal(results):
    # A closed SDK assertion failure is a real observation, NOT a setup failure
    # or a PASS. The approved gate is execution and full accounting, not greenness.
    for side in triage.PINS:
        r = results[side]
        if set(r) != set(plan(side)) or any(r[n] not in ('PASS', 'FAIL') for n in SDK_TESTS):
            return False
        if r['control'] != 'FRAMEWORK_TIMEOUT':
            return False
        if side == 'base':
            if r['ready'] != 'TIMEOUT_REPRODUCED' or r['workspace'] not in ('PASS', 'FRAMEWORK_TIMEOUT'):
                return False
        elif r['regression'] != 'PASS' or r['ready'] != 'COMPLETED' or r['workspace'] != 'PASS':
            return False
    return True


def special():
    path = OUT / 'sdk-manifest.json'
    manifest = triage.load(path)
    sdk.verify(ROOT, manifest)
    pins()
    meta, results = {}, {}
    for side in triage.PINS:
        app, raw = ROOT / side / 'app', OUT / side
        meta[side] = triage.environment(side, 'special', app=app, raw=raw)
        args, _, timeout = triage.SETUP['pub']
        check(run(raw, app, 'pub', args, split=True, timeout=timeout) == 0, f'{side} pub get failed')
    pair = pair_status(meta['base'], meta['head'])
    save(OUT / 'pair.json', pair)
    check(pair['status'] == 'MATCH', 'host mismatch')
    pins()
    for side in triage.PINS:
        app, raw = ROOT / side / 'app', OUT / side
        results[side] = {}
        for name, (target, options) in plan(side).items():
            try:
                result = execute(side, app, raw, name, target, options)
            except Exception:
                (raw / (name + '-error.log')).write_text(traceback.format_exc())
                result = 'INCOMPLETE'
            results[side][name] = result
            save(OUT / 'observations.json', results)
        pins()
        sdk.verify(ROOT, manifest)
    status = 'READY_FOR_FORMAL' if ready_for_formal(results) else 'BLOCKED_INCOMPLETE'
    save(OUT / 'special.json', dict(status=status, results=results, pins=triage.PINS,
                                   tool=os.environ['GITHUB_SHA'], run=os.environ['RUN_KEY'],
                                   sdk_sha256=digest(path), pr_verdict='NOT_EVALUATED'))
    triage.summary(status + ' (diagnostic only; no product verdict)')
    return status == 'READY_FOR_FORMAL'


def compare_inputs():
    key, sha = os.environ['RUN_KEY'], os.environ['EXPECTED_SDK']
    preflight = ROOT / 'inputs' / f'{key}-special'
    path = preflight / 'sdk-manifest.json'
    sdk.validate_manifest(triage.load(path))
    record = triage.load(preflight / 'special.json')
    check(record['run'] == key and record['tool'] == os.environ['GITHUB_SHA'] and
          record['status'] == 'READY_FOR_FORMAL' and ready_for_formal(record['results']) and
          digest(path) == sha == record['sdk_sha256'], 'preflight binding')
    for phase in ('primary', 'repeat'):
        for part in triage.parts(phase):
            check(digest(triage.input_dir('raw', part) / 'sdk-manifest.json') == sha,
                  f'{part}: missing or changed SDK input')
    save(triage.REPORT / 'sdk-manifest.json', triage.load(path))
    save(triage.REPORT / 'special.json', record)


if __name__ == '__main__':
    try:
        if {'prepare': prepare, 'special': special, 'compare': compare_inputs}[sys.argv[1]]() is False:
            sys.exit(2)
    except Exception:
        dest = triage.REPORT if sys.argv[1] == 'compare' else OUT
        save(dest / 'setup-error.json', dict(status='BLOCKED_SETUP', error=traceback.format_exc()))
        triage.summary('BLOCKED_SETUP: no product attribution; see setup-error.json')
        raise
