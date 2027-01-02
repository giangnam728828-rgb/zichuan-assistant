"""PR #5 exact-SHA diagnostic runner. Invoked at the workflow workspace root.

measure: raw/ contains each attempt and its system/checkout/inventory records.
receipt: index/ carries the failed-member list and raw archive ID + SHA-256.
compare: replay downloaded artifacts from inputs/ into report/; no Flutter needed.
"""
import csv
import json
import os
import re
import subprocess
import sys
import traceback
from collections import Counter, defaultdict
from pathlib import Path
from urllib.parse import unquote

from pr5_flutter_command import now, run, save, verify_record
from pr5_flutter_pairing import (fingerprint, host_environment, host_issues, pair_status,
                                 paired_shards, probe, subject_plan)

from pr5_flutter_events import case_key, check, classify, digest, parse, strict_json

ROOT = Path.cwd()
PART = os.environ.get('PART', '')
RAW = ROOT / 'raw' / PART
REPORT = ROOT / 'report'
APP = ROOT / (PART.split('-')[1] if PART else 'base') / 'app'
TOOL = ROOT / 'diagnostic'
ENV = os.environ
PINS = {
    'base': ('f567728ac489115953ed7f110d2c3c39caaea68f', '61890f8a25789af7945d33fb63429a642f7f6590'),
    'head': ('e1b0e21c9b7fe5c8b2c0cbcfed18e57d3047c654', 'ace490904ce9c9852f8cd7a3c2d4706988436721'),
}
LOCK = '3ca413148b8502ce6846f4cc29cf6995f10b46a853f9e0bc474a8020abebedf7'
FOCUSED = [
    ['test/collab/collab_session_book_test.dart'],
    ['test/chat/compact_composer_test.dart'],
    ['test/arch/import_direction_test.dart', 'test/icons/app_icons_test.dart'],
    ['test/landscape/landscape_geometry_test.dart', 'test/settings/index/index_sync_test.dart'],
]
ATTEMPTS = ('primary', 'repeat1', 'repeat2', 'repeat3', 'focused')


def load(path):
    return strict_json(path.read_text())


def summary(text):
    print(text)
    if 'GITHUB_STEP_SUMMARY' in ENV:
        with open(ENV['GITHUB_STEP_SUMMARY'], 'a') as stream:
            print(text, file=stream)


def output(*args, cwd=APP):
    return subprocess.check_output(args, cwd=cwd, text=True, stderr=subprocess.STDOUT).strip()


def git(path, expr):
    return output('git', 'rev-parse', expr, cwd=path)


SETUP = {
    'pub': (['flutter', 'pub', 'get', '--enforce-lockfile'], False, 600),
    'planner': (['python3', '-m', 'unittest', 'discover', '-s', 'tool', '-p', 'test_bundle_tests.py', '-v'], False, 120),
    'targets': (['python3', 'tool/bundle_tests.py', '--shard', '0/1'], True, 120),
}
TEST = ['flutter', 'test', '--no-pub', '--reporter', 'expanded', '--file-reporter']


def limit(name, part=''):
    if name == 'focused':
        return 600
    if name == 'primary':
        return 4800
    # Run 53103137543: six serial 600s framework timeouts in the Base
    # workspace suite, not six concurrent waits. Keep the native timeout,
    # full target list and three separate invocations. Only the watchdog
    # differs: 6*600+800 on Base; HEAD took <=124s (allow two extra waits).
    # Paired job: 240+95 min of measurement + 20 min outside those steps.
    return {'repeat-base-1': 4400, 'repeat-head-1': 1500}.get(part, 2200)


def verify_env(meta):
    side, fp, source = meta['side'], meta['host'], meta['source']
    check((source['commit'], source['tree']) == PINS[side], 'wrong subject SHA/tree')
    check(meta['tool'] == ENV['GITHUB_SHA'] and meta['run'] == ENV['RUN_KEY'], 'wrong tool or run')
    check(meta['host_sha256'] == fingerprint(fp) and meta['source_sha256'] == fingerprint(source),
          'fingerprint digest mismatch')
    check(re.fullmatch('[a-f0-9-]{36}', meta['pair_id']), 'missing job identity')
    unavailable = host_issues(fp)
    check(not unavailable, f'unavailable host fields: {unavailable}')
    check(source['lock'] == LOCK and fp['os'] == ['ubuntu', '24.04'] and fp['arch'] == 'x86_64', 'OS/lock')
    check(all(re.fullmatch('[a-f0-9]{64}', source[k]) for k in ('planner', 'helper')), 'source helpers')
    check(fp['matched'] in fp['fonts'] and 'NotoSansCJK' in fp['matched']
          and str(Path(fp['matched']).parent) == meta['font_dir'], 'image/fonts')
    check(fp['locale'] == ['C.UTF-8', 'C.UTF-8'] and fp['timezone'] == 'Asia/Shanghai', 'locale/timezone')
    check(fp['flutter']['frameworkVersion'] == '3.50.1' and fp['flutter']['dartSdkVersion'] == '3.14.0'
          and re.search(r'Dart SDK version: 3\.14\.0\b', fp['dart'])
          and re.search(r'version "21[."]', fp['java']), 'toolchain')


def environment(side, shard, *, app=APP, raw=RAW):
    host, version = host_environment()
    source = dict(commit=probe(git, app, 'HEAD'), tree=probe(git, app, 'HEAD^{tree}'),
                  lock=probe(digest, app / 'pubspec.lock'), planner=probe(digest, app / 'tool/bundle_tests.py'),
                  helper=probe(digest, app / 'test/support/bundle.dart'))
    meta = dict(side=side, shard=shard, run=ENV['RUN_KEY'], part=PART, pair_id=ENV.get('PAIR_ID', 'unavailable'),
                sampled_at=now(), tool=probe(git, TOOL, 'HEAD'), tool_tree=probe(git, TOOL, 'HEAD^{tree}'),
                host=host, host_sha256=fingerprint(host), source=source, source_sha256=fingerprint(source),
                flutter_version=version, font_dir=ENV.get('DSH_TEST_FONT_DIR', 'unavailable'))
    save(raw / 'environment.json', meta)
    verify_env(meta)
    return meta


def setup(name):
    args, split, timeout = SETUP[name]
    check(run(RAW, APP, name, args, split, timeout) == 0, f'{name} failed')


def inventory(side, shard):
    for s in PINS:
        check(git(ROOT / s, 'HEAD') == PINS[s][0], f'wrong paired checkout: {s}')
    plans = {s: subject_plan(ROOT / s / 'app') for s in PINS}
    manifest = plans[side]
    owner = paired_shards(plans)[side]
    # Use each unmodified planner to generate ALL original bundles. The paired
    # partition only changes which runner executes them, never their members.
    setup('targets')
    all_targets = (RAW / 'targets.txt').read_text().splitlines()
    check(Counter(all_targets) == Counter(owner.keys()), 'planner target mismatch')
    targets = [t for t in all_targets if owner[t] == shard]
    check(targets, 'empty shard')
    sys.path.insert(0, str(APP / 'tool'))
    import bundle_tests as planner
    for target in targets:
        if target.startswith('test/_bundles/'):
            check(planner.MEMBER.findall(Path(target).read_text()) == manifest['plan'][target], 'bundle membership')
    manifest['targets'] = targets
    save(RAW / 'inventory.json', manifest)
    return manifest


def store_image(path):
    check(path.is_file() and path.resolve().is_relative_to(APP / 'test'), f'invalid image {path}')
    dest = RAW / 'golden' / (digest(path) + '.png')
    dest.parent.mkdir(exist_ok=True)
    if not dest.exists():
        dest.write_bytes(path.read_bytes())
    return str(dest.relative_to(RAW))


def dimension_diff(master, actual, dest):
    # Flutter reports diffPercent=1 for a size mismatch, without producing a diff.
    # Supplementary mask: align top-left, count non-overlap once, never resize.
    from PIL import Image, ImageChops
    a, b = [Image.open(path).convert('RGBA') for path in (master, actual)]
    w, h = min(a.width, b.width), min(a.height, b.height)
    rect = 0, 0, w, h
    channels = ImageChops.difference(a.crop(rect), b.crop(rect)).split()
    changed = channels[0]
    for band in channels[1:]:
        changed = ImageChops.lighter(changed, band)
    mask = Image.new('L', (max(a.width, b.width), max(a.height, b.height)))
    for image in (a, b):
        mask.paste(255, (0, 0, *image.size))
    mask.paste(changed.point(lambda v: 255 if v else 0), rect)
    mask.save(dest)
    area = a.width * a.height + b.width * b.height - w * h
    return 100 * mask.histogram()[255] / area


def snapshot():
    return {p: p.stat().st_mtime_ns for p in Path('test').glob('**/failures/*.png')}


def capture(name, before, rows, problems):
    fresh = {p: store_image(p) for p, stamp in snapshot().items() if before.get(p) != stamp}
    save(RAW / (name + '-png.json'), {str(p): v for p, v in fresh.items()})
    linked, used = [], set()
    for row in rows:
        parent = Path(row['file']).parent
        for image in row['images']:
            baseline = parent / unquote(image['name'])
            item = dict(**image, key=case_key(row), baseline_path=str(baseline), attempt=name)
            prefix = parent / 'failures' / baseline.stem
            try:
                check(image['parser_status'] == 'PARSED', 'PARSER_INCOMPLETE')
                check(prefix not in used, 'ambiguous Golden output overwritten within invocation')
                used.add(prefix)
                item['baseline'] = store_image(baseline)
                for kind in ('masterImage', 'testImage', 'isolatedDiff', 'maskedDiff'):
                    item[kind] = fresh.get(Path(f'{prefix}_{kind}.png'), '')
                check(item['masterImage'] and item['testImage'], 'missing fresh Flutter output')
                if image['kind'] == 'dimension':
                    dest = RAW / 'golden' / f'{name}-{row["id"]}-{image["line"]}-union.png'
                    item['union_percent'] = dimension_diff(RAW / item['masterImage'], RAW / item['testImage'], dest)
                    item['union_mask'] = str(dest.relative_to(RAW))
                else:
                    check(item['percent'] and item['pixels'] and item['isolatedDiff'], 'missing Flutter percentage or pixel diff')
            except (ValueError, OSError) as error:
                item['problem'] = str(error)
                problems.append(f'{name}: {prefix}: {error}')
            linked.append(item)
    save(RAW / (name + '-goldens.json'), linked)


def invocation(name, targets, plan, failed, sdk_tests=()):
    before = snapshot()
    path = RAW / (name + '.jsonl')
    (RAW / (name + '-targets.txt')).write_text(''.join(t + '\n' for t in targets))
    cmd, rows, health = run(RAW, APP, name, [*TEST, f'json:{path}', *targets],
                            timeout=limit(name, PART), report=(targets, plan))
    code = cmd['exit']
    if health is None:
        health = dict(counts={}, unreached=[f for t in targets for f in plan.get(t, [t])], evidence_complete=False,
                      problems=[cmd.get('report_error', 'missing test stream')])
    save(RAW / (name + '-stats.json'), health)
    issues = list(health['problems'])
    for row in rows:
        if row['file'] in sdk_tests and row['status'] == 'SKIP':
            issues.append(f'BLOCKED_SETUP: SDK test skipped: {row["file"]}: {row["title"]}')
    if not cmd['jsonl_complete'] or not health['evidence_complete'] or health['unreached']:
        issues.append(f'{name}: incomplete test coverage ({cmd["status"]})')
    if failed is not None and not health['evidence_complete']:
        # A partial stream cannot drive the normal --failed selector on its own.
        failed.update(health['unreached'])
        for row in rows:
            if row['status'] in ('FAIL', 'INCOMPLETE'):
                failed.update(plan.get(row['file'], [row['file']]))
    if failed is not None and code != 0 and path.is_file():
        select = name + '-failed'
        rc = run(RAW, APP, select, ['python3', 'tool/bundle_tests.py', '--failed', str(path)], True, 120)
        if rc == 0:
            failed.update((RAW / (select + '.txt')).read_text().splitlines())
        else:
            issues.append(f'{name} --failed aborted')
    capture(name, before, rows, issues)
    summary(f'{name}: tests {health["counts"]}, exit={code}, unreached={len(health["unreached"])}')
    return issues


def input_dir(kind, part):
    return ROOT / 'inputs' / f'{ENV["RUN_KEY"]}-{kind}-{part}'


def parts(phase):
    return [f'{phase}-{side}-{n}' for side in PINS for n in range(4)]


def selection(problems):
    union = set()
    for part in parts('primary'):
        try:
            union.update(verified_receipt(part)['failed'])
        except INPUT_ERRORS as exc:
            # Still isolate every known failure on both sides. A partial union can never pass.
            problems.append(f'{part} incomplete selection receipt: {exc}')
    return union


def verify_sdk():
    from pr5_flutter_sdk import verify
    try:
        manifest = ROOT / 'special/sdk-manifest.json'
        check(digest(manifest) == ENV['EXPECTED_SDK'], 'SDK preflight digest mismatch')
        data = load(manifest)
        verify(ROOT, data)
        save(RAW / 'sdk-manifest.json', data)
        save(RAW / 'node.json', load(ROOT / 'special/node.json'))
        return {ref['test'].removeprefix('app/') for ref in data['scan'][ENV['PART'].split('-')[1]]['references']}
    except Exception as exc:
        summary(f'BLOCKED_SETUP: {exc}')
        save(RAW / 'setup-error.json', dict(status='BLOCKED_SETUP', error=str(exc)))
        raise


def measure():
    phase, side, number = ENV['PART'].split('-')
    sdk_tests = verify_sdk()
    shard = int(number)
    os.chdir(APP)
    environment(side, shard)
    setup('pub')
    check(digest('pubspec.lock') == LOCK, 'lock changed')
    setup('planner')
    if shard == 0 and phase == 'primary':
        objects = output('git', 'ls-tree', '-r', 'HEAD', '--', 'lib', 'assets/skills/dsh-go-ui')
        save(RAW / 'sources.json', {p: info.split()[2] for info, p in
                                    (line.split('\t', 1) for line in objects.splitlines())})
    inv = inventory(side, shard)
    mine = {f for target in inv['targets'] for f in inv['plan'][target]}
    failed, problems = set(), []
    if phase == 'primary':
        commands = [('focused', FOCUSED[shard]), ('primary', inv['targets'])]
    else:
        union = selection(problems)
        chosen = sorted(union & mine)
        save(RAW / 'selection.json', dict(union=sorted(union), chosen=chosen))
        commands = [(n, chosen) for n in ATTEMPTS[1:4]] if chosen else []
    for name, targets in commands:
        try:
            problems.extend(invocation(name, targets, inv['plan'], failed if phase == 'primary' else None, sdk_tests))
        except Exception:
            problems.append(traceback.format_exc())
            # Preserve images on reporter or process failure too.
            save(RAW / (name + '-emergency.json'), {str(p): store_image(p) for p in snapshot()})
    verify_sdk()
    if not failed <= inv['files'].keys():
        problems.append('unmapped failed members')
    if output('git', 'status', '--porcelain', '--untracked-files=no', '--', 'lib', 'test', 'assets', 'pubspec.lock'):
        problems.append('tracked app inputs changed')
    save(RAW / 'result.json', dict(failed=sorted(failed), problems=problems, attempts=[n for n, _ in commands]))
    check(not problems, str(problems[:5]))
    summary('Execution complete. Test outcomes above are independent of diagnostic execution status.')


def receipt():
    part = ENV['PART']
    info = load(RAW / 'result.json') if (RAW / 'result.json').exists() else dict(failed=[], problems=['no result'])
    rec = dict(part=part, run=ENV['RUN_KEY'], tool=ENV['GITHUB_SHA'], failed=info['failed'], problems=info['problems'],
               id=ENV['ARCHIVE_ID'], sha256=ENV['ARCHIVE_SHA'].removeprefix('sha256:'),
               files={str(p.relative_to(RAW)): digest(p) for p in RAW.rglob('*') if p.is_file()})
    save(ROOT / 'index' / part / 'receipt.json', rec)
    summary(f"{part} raw artifact {rec['id']} SHA-256 {rec['sha256']}")


PRIORITIES = {
    'A': 'chat/chat_code_selection_scroll chat/chat_completion_anchor chat/compact_composer chat/empty_actions '
         'chat/run_info_golden media/generate_mode integration/wiring shell/adaptive/adaptive_home landscape/landscape_golden',
    'B': 'performance/performance_golden bots/bots_golden settings/settings_ia_golden settings/settings_pages_golden '
         'settings/background_guide system_entry/ohos_launcher_config',
    'C': 'wallpaper/wallpaper_contrast wallpaper/wallpaper_editor wallpaper/wallpaper_screens shell/quick_panel_golden '
         'shell/adaptive/adaptive_home',
    'D': 'plugins/native/native_icons plugins/view/plugin_view_styles_model plugins/native/native_slots_golden '
         'plugins/view/plugin_card_fold plugin_config/plugin_config_golden ui_config/widgets ui_config/schema_sync',
    'E': 'phone/phone_unlock phone/phone_golden pets/pet_parts web/web_mode collab/v43_history_and_recover '
         'community/community_page motion/fluid_motion',
}
REVIEW = {
    'A': 'ui/chat/chat_list ui/chat/chat_screen ui/chat/composer ui/shell/adaptive/adaptive_scaffold',
    'B': 'ui/theme/accent state/appearance_state',
    'C': 'wallpaper/wallpaper_look ui/shell/adaptive/adaptive_scaffold',
    'D': 'ui_config/ui_config_parser ui_config/ui_config_schema',
    'E': 'ui/phone/phone_unlock_page l10n/gen/app_localizations_zh',
}
GROUPS = defaultdict(str)
for group, tests in PRIORITIES.items():
    for test in tests.split():
        GROUPS[f'test/{test}_test.dart'] += group


def table(name, rows, columns=()):
    path = REPORT / name
    path.parent.mkdir(parents=True, exist_ok=True)
    keys = dict.fromkeys(columns)
    for row in rows:
        keys.update(dict.fromkeys(row))
    with path.open('w', encoding='utf-8-sig', newline='') as stream:
        writer = csv.DictWriter(stream, fieldnames=keys)
        writer.writeheader()
        for row in rows:
            writer.writerow({k: json.dumps(v, ensure_ascii=False) if isinstance(v, (dict, list, tuple)) else v
                             for k, v in row.items()})


# Invalid artifacts are data, not exceptions that should abort the other 15 parts.
INPUT_ERRORS = (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError, OverflowError, RecursionError)


def problem(part, step, error, command=None):
    phase, side, number = part.split('-')
    return dict(part=part, job=phase, shard=int(number), side=side, step=step,
                workflow_step=f'Measure {side} and retain observations' if command else step,
                command=command, command_file=f'{command}-command.json' if command else None,
                reason=str(error)[:1000])


def verified_receipt(part):
    rec = load(input_dir('index', part) / 'receipt.json')
    check(rec['part'] == part and rec['run'] == ENV['RUN_KEY'] and rec['tool'] == ENV['GITHUB_SHA'], 'receipt')
    check(rec['id'].isdigit() and re.fullmatch('[0-9a-f]{64}', rec['sha256']), 'invalid receipt')
    check(isinstance(rec['failed'], list) and all(isinstance(x, str) for x in rec['failed']), 'bad selection')
    check(isinstance(rec['problems'], list) and isinstance(rec['files'], dict), 'bad manifest')
    return rec


def verify_archive(part, rec, errors):
    raw = input_dir('raw', part)
    actual = {str(p.relative_to(raw)) for p in raw.rglob('*') if p.is_file()}
    damaged = set()
    for file in sorted(actual | rec['files'].keys()):
        path = raw / file
        valid = (file in actual and path.resolve().is_relative_to(raw.resolve())
                 and digest(path) == rec['files'].get(file))
        if not valid:
            # Isolate failed attempts without trusting their contents or losing siblings.
            if file.endswith('-command.json'):
                errors.append(problem(part, 'archive', f'missing/unlisted/corrupt {file}', file.removesuffix('-command.json')))
            elif Path(file).stem in ATTEMPTS and file.endswith(('.jsonl', '.log')):
                damaged.add(Path(file).stem)
                errors.append(problem(part, 'archive', f'missing/unlisted/corrupt {file}', Path(file).stem))
            else:
                raise ValueError(f'missing/unlisted/corrupt {file}')
    result = load(raw / 'result.json')
    check(result['failed'] == rec['failed'] and result['problems'] == rec['problems'], 'selection receipt')
    for issue in result['problems']:
        errors.append(problem(part, 'measure', issue))
    return result, damaged


def command_record(raw, rec, name):
    path = raw / (name + '-command.json')
    check(path.is_file(), f'missing {path.name}')
    check(rec['files'].get(path.name) == digest(path), f'unlisted or corrupt {path.name}')
    return load(path)


def replay(raw, rec, name, targets, plan, primary, damaged, errors):
    cmd = command_record(raw, rec, name)
    timeout = None
    if cmd.get('status') == 'TIMEOUT' or cmd.get('timed_out') is True:
        # Register the blocker before checking files. Unknown counts are not zero.
        timeout = problem(rec['part'], 'timeout', 'TIMEOUT: no test exit status', name)
        timeout.update(artifact=rec['id'], log_file=name + '.log', jsonl_file=name + '.jsonl',
                       partial_event_count=None, observation_count=None, incomplete_tests=None)
        errors.append(timeout)
    check(name not in damaged, 'damaged attempt archive')
    reporter = cmd['argv'][6]
    path = raw / (name + '.jsonl')
    check(reporter.startswith('json:') and reporter.endswith(f'/{name}.jsonl'), 'bad reporter path')
    if timeout:
        # The reporter can be local or point back to raw/<part> on the measuring runner.
        check(reporter == f'json:{path}' or (reporter.startswith('json:/') and
              reporter.endswith(f'/raw/{rec["part"]}/{path.name}')), 'wrong TIMEOUT reporter path')
    verify_record(raw, name, cmd, [*TEST, reporter, *targets], limit(name, rec['part']))
    check(cmd['log_bytes'] or cmd['timed_out'], 'empty log')
    check((raw / (name + '-targets.txt')).read_text().splitlines() == targets, 'incorrect targets')
    events = Counter() if timeout else None
    rows, stats = parse(path, targets, plan, cmd['exit'], event_counts=events)
    if timeout:
        timeout.update(argv=cmd['argv'], timeout=cmd['timeout'], partial_event_count=sum(events.values()),
                       event_counts=dict(events), observation_count=len(rows), incomplete_tests=stats['incomplete_tests'])
    try:
        check(stats == load(raw / (name + '-stats.json')), 'reporter replay mismatch')
        check(cmd['jsonl_complete'] is (stats['stream_complete'] and not cmd['timed_out'])
              and cmd['incomplete_tests'] == stats['incomplete_tests'], 'contradictory reporter completeness')
        if 'diagnostic_status' in cmd:
            expected = 'COMPLETE' if stats['evidence_complete'] and cmd['jsonl_complete'] else 'INCOMPLETE'
            check(cmd['diagnostic_status'] == expected, 'diagnostic replay mismatch')
        gold = verify_indexes(raw, rec, name, rows, primary, cmd, reporter)
    except INPUT_ERRORS as exc:
        if not timeout:
            raise
        # A broken derived index cannot invalidate independently verified raw events.
        errors.append(problem(rec['part'], 'reporter', exc, name))
        gold = []
    return rows, stats, gold


def verify_indexes(raw, rec, name, rows, primary, cmd, reporter):
    if primary and cmd['exit']:
        select = name + '-failed'
        selector = command_record(raw, rec, select)
        verify_record(raw, select, selector, ['python3', 'tool/bundle_tests.py', '--failed', reporter[5:]], 120, True)
        check(selector['exit'] == 0 and set((raw / (select + '.txt')).read_text().splitlines()) <= set(rec['failed']),
              'invalid failed-member selection')
    gold = load(raw / (name + '-goldens.json'))
    expected = [(case_key(r), image) for r in rows for image in r['images']]
    check(isinstance(gold, list) and len(gold) == len(expected), 'missing Golden index')
    for item, (key, image) in zip(gold, expected):
        check(tuple(item['key']) == key and item['attempt'] == name and not item.get('problem')
              and all(item[k] == v for k, v in image.items()) and item['parser_status'] == 'PARSED',
              'Golden replay mismatch')
        diff = 'union_mask' if image['kind'] == 'dimension' else 'isolatedDiff'
        check(all(item[k] in rec['files'] for k in ('baseline', 'masterImage', 'testImage', diff)),
              'missing Golden files')
    return gold


def validate_inventory(raw):
    inv = load(raw / 'inventory.json')
    targets = (raw / 'targets.txt').read_text().splitlines()
    check(Counter(targets) == Counter(inv['plan'].keys()) and all(t.startswith('test/') for t in targets),
          'planner output mismatch')
    check(inv['targets'] and isinstance(inv['targets'], list) and set(inv['targets']) <= inv['plan'].keys(),
          'invalid shard')
    check(inv['counts']['files'] == len(inv['files']) and inv['counts']['shards'] == 4, 'invalid counts')
    check(all(re.fullmatch('test/.+_test[.]dart', f) and re.fullmatch('[a-f0-9]{64}', sha)
              for f, sha in inv['files'].items()), 'invalid member')
    check(all(type(w) is int and w > 0 for w in inv['weights'].values()), 'bad weights')
    check(all(isinstance(v, list) and all(f in inv['files'] for f in v) for v in inv['plan'].values()),
          'invalid bundle')
    paired_shards({'single': inv})  # also check the exact member partition
    return inv


def collect():
    observations = defaultdict(dict)
    manifests, meta, artifacts, stats, goldens, errors = {}, {}, {}, {}, [], []
    union, receipts, shards = set(), {}, {}
    coverage, repeated = defaultdict(Counter), defaultdict(Counter)
    all_parts = parts('primary') + parts('repeat')
    for part in all_parts:
        try:
            rec = verified_receipt(part)
            receipts[part] = rec
            artifacts[part] = dict(id=rec['id'], sha256=rec['sha256'], name=input_dir('raw', part).name)
            if part.startswith('primary-'):
                union.update(rec['failed'])
        except INPUT_ERRORS as exc:
            errors.append(problem(part, 'receipt', exc))
    for part, rec in receipts.items():
        phase, side, number = part.split('-')
        raw = input_dir('raw', part)
        try:
            result, damaged = verify_archive(part, rec, errors)
        except INPUT_ERRORS as exc:
            errors.append(problem(part, 'archive', exc))
            continue
        try:
            m = load(raw / 'environment.json')
            check(m['part'] == part and m['side'] == side and m['shard'] == int(number), 'wrong job')
            meta[part] = m
            verify_env(m)
        except INPUT_ERRORS as exc:
            errors.append(problem(part, 'environment', exc))
        for name, (args, split, timeout) in SETUP.items():
            try:
                cmd = command_record(raw, rec, name)
                verify_record(raw, name, cmd, args, timeout, split)
                check(cmd['exit'] == 0, 'setup failed')
            except INPUT_ERRORS as exc:
                errors.append(problem(part, 'measure', exc, name))
        try:
            inv = validate_inventory(raw)
            base_inv = manifests.setdefault(side, inv)
            check(all(inv[k] == base_inv[k] for k in ('plan', 'files', 'weights', 'counts')), 'inventory drift')
            mine = {f for t in inv['targets'] for f in inv['plan'][t]}
            if phase == 'primary':
                coverage[side].update(inv['targets'])
                shards[side, number] = inv
                required = {'primary': inv['targets'], 'focused': FOCUSED[int(number)]}
                check(set(rec['failed']) <= inv['files'].keys(), 'unknown failed member')
            else:
                if inv != shards.get((side, number)):
                    errors.append(problem(part, 'selection', 'missing or different primary plan'))
                selection_record = load(raw / 'selection.json')
                known = set(selection_record['union'])
                chosen = sorted(mine & known)
                check(selection_record == dict(union=sorted(known), chosen=chosen), 'missing repeat members')
                # A missing primary receipt can shrink the reconstructed union. Keep
                # independently verified repeats but never attribute from that union.
                if known != union:
                    errors.append(problem(part, 'selection', 'cannot verify complete repeat union'))
                repeated[side].update(chosen)
                required = {name: chosen for name in ATTEMPTS[1:4]} if chosen else {}
            check(Counter(result['attempts']) == Counter(required.keys()), 'wrong invocation list')
        except INPUT_ERRORS as exc:
            errors.append(problem(part, 'inventory/selection', exc))
            continue
        for name, targets in required.items():
            try:
                rows, health, images = replay(raw, rec, name, targets, inv['plan'], phase == 'primary', damaged, errors)
                if not health['evidence_complete'] or health['problems'] or health['unreached']:
                    errors.append(problem(part, 'reporter', f'incomplete report: {health["problems"][:3]}, '
                                          f'unreached={len(health["unreached"])}', name))
                batch = {}
                for row in rows:
                    key = case_key(row)
                    check(key not in observations[side, name] and key not in batch, f'duplicate key {key}')
                    if phase == 'primary' and row['status'] == 'FAIL':
                        needed = inv['plan'].get(row['file'], [row['file']])
                        if not set(needed) <= set(rec['failed']):
                            check(health['exit'] is None, 'failure missing from isolated reruns')
                            errors.append(problem(part, 'selection', 'failure missing from isolated reruns', name))
                    event = f'{name}.jsonl:L{row["begin"]}'
                    if row['end']:
                        event += f'-L{row["end"]}'
                    row.update(part=part, artifact=rec['id'], event=event)
                    batch[key] = row
                linked = [dict(part=part, artifact=rec['id'], side=side, **im) for im in images]
                stats[part + '/' + name] = health
                observations[side, name].update(batch)
                goldens.extend(linked)
            except INPUT_ERRORS as exc:
                errors.append(problem(part, 'measure', exc, name))
    # A complete stream may still omit a case from an earlier run. Block attribution
    # globally instead of silently classifying other failures on incomplete evidence.
    for side in PINS:
        expected_cases = {k for k, row in observations[side, 'primary'].items()
                          if k[0] in union and not row['load'] and not row['hidden']}
        for name in ATTEMPTS[1:4]:
            missing = sorted(expected_cases - observations[side, name].keys())
            if missing:
                errors.append(dict(side=side, command=name, step='repeat coverage',
                                   reason=f'{len(missing)} missing cases', examples=missing[:5]))
    if len({a['id'] for a in artifacts.values()}) != 16:
        errors.append(dict(step='receipts', reason='missing or duplicate raw receipt'))
    if manifests.keys() == PINS.keys():
        expected = paired_shards(manifests)
        for side, inv in manifests.items():
            if coverage[side] != Counter(inv['plan'].keys()) or repeated[side] != Counter(union & inv['files'].keys()):
                errors.append(dict(side=side, step='coverage', reason='incomplete primary/repeat coverage'))
            for i in range(4):
                wanted = {t for t, n in expected[side].items() if n == i}
                if set(shards.get((side, str(i)), {}).get('targets', [])) != wanted:
                    errors.append(problem(f'primary-{side}-{i}', 'pairing', 'wrong paired shard placement'))
    else:
        errors.append(dict(step='coverage', reason='missing subject inventory'))
    return observations, manifests, meta, artifacts, stats, goldens, errors, union


def matrix(obs, inventories, drift, union, complete_evidence):
    keys = sorted(set().union(*(r.keys() for r in obs.values())))
    by_file, rows, missing = defaultdict(list), [], defaultdict(set)
    for side in PINS:
        for row in obs[side, 'primary'].values():
            if row['load']:
                missing[side].update(inventories[side]['plan'].get(row['target'], [row['file']]))
    for key in keys:
        f, title, variant, occ = key
        record = dict(file=f, title=title, variant=variant, occurrence=occ, priority=GROUPS.get(f, ''))
        pair, complete, only, images = [], True, '', []
        mismatch = False
        for side in PINS:
            states = []
            for name in ATTEMPTS:
                row = obs[side, name].get(key)
                states.append(row['status'] if row else '-')
                col = side + '_' + name
                record[col] = states[-1]
                if row:
                    phase, _, shard = row['part'].split('-')
                    mismatch |= f'{phase}-{shard}' in drift
                    record[col + '_ref'] = f'{row["artifact"]}/{row["event"]}@{row["id"]}'
                    images.extend(im['name'] for im in row['images'])
                    if row['status'] == 'FAIL':
                        record[col + '_failure'] = row['first']
            if f in union and f in inventories[side]['files'] and f not in missing[side]:
                if states[0] in ('PASS', 'FAIL') and any(v == '-' for v in states[1:4]):
                    complete = False
            pair.append(states)
        b, h = pair
        if f.startswith('test/_bundles/'):
            # Do not silently join two different bundles just because their ordinals match.
            complete &= inventories['base']['plan'].get(f) == inventories['head']['plan'].get(f)
        elif (b[0] == '-') != (h[0] == '-'):
            absent, present = ('base', 'head') if b[0] == '-' else ('head', 'base')
            before, after = [inventories[s]['files'].get(f) for s in (absent, present)]
            if f not in missing[absent] and before != after and all(v == '-' for v in (b if absent == 'base' else h)):
                only = present.upper() + '_ONLY_TEST'
        category, reason = classify(pair, mismatch, only, complete and complete_evidence)
        failure = 'FAIL' in b + h
        first_golden = any('Golden "' in record.get(side + '_primary_failure', '') or
                           'non-existent file:' in record.get(side + '_primary_failure', '') for side in PINS)
        record.update(category=category, reason=reason, any_failure=failure,
                      primary_failure='FAIL' in (b[0], h[0]), golden=bool(images), golden_keys=sorted(set(images)),
                      primary_first_golden=first_golden, unresolved=failure and not category)
        rows.append(record)
        by_file[f].append(record)
    files = []
    for f in sorted(set(by_file) | GROUPS.keys() | set().union(*(i['files'] for i in inventories.values()))):
        members = by_file[f]
        file_row = dict(file=f, priority=GROUPS.get(f, ''),
                        categories=dict(Counter(r['category'] or 'unresolved' for r in members if r['any_failure'])))
        for side in PINS:
            file_row[side + '_sha256'] = inventories[side]['files'].get(f, '')
            file_row[side + '_load_blocked'] = f in missing[side]
            for name in ATTEMPTS:
                col = side + '_' + name
                file_row[col] = dict(Counter(r[col] for r in members if r[col] != '-'))
        files.append(file_row)
    return rows, files


def compare():
    obs, inv, meta, artifacts, stats, goldens, errors, union = collect()
    pairs, drift, sources = {}, {}, []
    for key in ('GITHUB_RUN_ID', 'GITHUB_RUN_ATTEMPT', 'GITHUB_SHA', 'RUN_KEY'):
        if not ENV.get(key):
            errors.append(dict(step='run identity', reason=f'missing {key}'))
    for key in ('SDK_OUTCOME', 'DOWNLOAD_OUTCOME', 'PRIMARY_OUTCOME', 'REPEAT_OUTCOME'):
        if ENV.get(key) != 'success':
            errors.append(dict(step=key, reason=ENV.get(key, 'unavailable')))
    for phase in ('primary', 'repeat'):
        for i in range(4):
            key = f'{phase}-{i}'
            try:
                pair = pair_status(*(meta[f'{phase}-{s}-{i}'] for s in PINS))
            except INPUT_ERRORS as exc:
                pair = dict(status='INSUFFICIENT_EVIDENCE', reason=str(exc))
            pairs[key] = pair
            if pair['status'] == 'ENV_MISMATCH':
                drift[key] = pair['differences']
            if pair['status'] != 'MATCH':
                errors.append(dict(job=phase, shard=i, step='pairing', reason=pair['status']))
    for side in PINS:
        part = f'primary-{side}-0'
        try:
            src = load(input_dir('raw', part) / 'sources.json')
            check(part in artifacts and src and all(re.fullmatch('[0-9a-f]{40}', v) for v in src.values()),
                  'invalid source list')
            sources.append(src)
        except INPUT_ERRORS as exc:
            errors.append(problem(part, 'sources', exc))
        inv.setdefault(side, dict(files={}, plan={}, counts={}))
    if len(sources) != 2:
        sources = [{}, {}]  # do not infer that an entire source tree was deleted
    rows, files = matrix(obs, inv, drift, union, not errors)
    changes = {p: [src.get(p) for src in sources] for p in sorted(sources[0].keys() | sources[1].keys())
               if sources[0].get(p) != sources[1].get(p)}
    save(REPORT / 'golden/source-delta.json', changes)
    for image in goldens:
        path = image['key'][0]
        groups = GROUPS.get(path, '')
        area = path.partition('/')[2].partition('/')[0]
        candidates = {f'lib/{p}.dart' for g in groups for p in REVIEW[g].split()}
        candidates.update(p for p in changes if f'/{area}/' in p or p.startswith('lib/ui/theme/'))
        image.update(source_candidates=sorted(candidates), changed_candidates=sorted(candidates & changes.keys()),
                     design_evidence='未核实；候选源码不等于因果，不得据此刷图')
    table('golden/index.csv', goldens, ['part', 'artifact', 'attempt', 'key', 'name'])
    table('per-test-results.csv', rows)
    table('per-file-results.csv', files)
    table('priority-files.csv', [r for r in files if r['priority']])
    failures = [r for r in rows if r['any_failure']]
    table('failures.csv', failures, ['file', 'title', 'category', 'reason'])
    with (REPORT / 'observations.jsonl').open('w') as stream:
        for (side, name), cases in sorted(obs.items()):
            for row in cases.values():
                print(json.dumps(dict(side=side, attempt=name, **row), ensure_ascii=False), file=stream)
    save(REPORT / 'environment.json', meta)
    save(REPORT / 'execution.json', stats)
    save(REPORT / 'pairs.json', pairs)
    save(REPORT / 'incomplete-evidence.json', errors)
    categories = ('BASELINE_FAILURE', 'HEAD_REGRESSION', 'HEAD_FIXED', 'FLAKY', 'HEAD_ONLY_TEST',
                  'BASE_ONLY_TEST', 'ENV_MISMATCH')
    def count(subset):
        c = Counter(r['category'] or 'unresolved' for r in subset)
        return {k: c[k] for k in (*categories, 'unresolved')}
    primary = [r for r in failures if r['primary_failure']]
    head = [r for r in primary if r['head_primary'] == 'FAIL']
    timeouts = [p for p in errors if p['step'] == 'timeout']
    data = dict(pins=PINS, diagnostic_sha=ENV.get('GITHUB_SHA'), run_id=ENV.get('GITHUB_RUN_ID'), timeouts=timeouts,
                attempt=ENV.get('GITHUB_RUN_ATTEMPT'), artifacts=artifacts, inventory={s: i['counts'] for s, i in inv.items()},
                evidence_complete=not errors, problems=errors, environment_differences=drift,
                host_pairs=pairs, attribution_blocked=bool(errors),
                status='INCOMPLETE_EVIDENCE' if errors else 'EVIDENCE_COLLECTED',
                primary_counts={s: dict(Counter(r['status'] for r in obs[s, 'primary'].values())) for s in PINS},
                all_observed_failures=count(failures), primary_union=count(primary), head_primary_failures=count(head),
                primary_golden=sum(r['primary_first_golden'] for r in primary),
                primary_non_golden=sum(not r['primary_first_golden'] for r in primary),
                additional_golden_signals=sum(r['golden'] and not r['primary_first_golden'] for r in primary),
                repeat_union=sorted(union), reported_test_failures=bool(failures), design_review='PENDING',
                pr_verdict='NOT_EVALUATED', stage2='BLOCKED_NOT_RUN (reference run 52950968021; out of scope)')
    save(REPORT / 'base-head-summary.json', data)
    lines = ['# PR #5 双版本诊断（自动证据，非验收）', '',
             f"evidence_complete={str(not errors).lower()}，运行 {data['run_id']} / 尝试 {data['attempt']}；工具 {data['diagnostic_sha']}",
             *(f'{s} {pin} / tree {tree}' for s, (pin, tree) in PINS.items()),
             f'环境差异字段：{drift}。执行证据问题 {len(errors)} 项，见 incomplete-evidence.json。', f"首跑：{data['primary_counts']}",
             f"HEAD 首跑失败分布：{count(head)}；两侧首跑失败并集：{count(primary)}。",
             f"含隔离及独立检查的失败并集：{count(failures)}。",
             '判定顺序：环境不一致、证据缺失、同模式波动、跨模式不一致、单侧、双侧首跑。',
             '仅重试失败不计首跑。缺失、加载中断及跳过不算成功。主类按完整标题键，改名不作相似匹配。',
             '原始事件位置见 observations.jsonl。图像路径相对对应原始工件；不同尺寸另给左上对齐并集掩码。',
             '需人工复核设计依据和源码，先处理加载与行为问题，禁止按比例更新 Golden。',
             '旧主门禁 52950968021 的 Stage 2 是 BLOCKED_NOT_RUN。本次没有运行或替代正式门禁。', '',
             '## 原始工件 ID / SHA-256', *(f"- {p}: {r['id']} / {r['sha256']}" for p, r in artifacts.items())]
    if timeouts:
        lines.append('## TIMEOUT 命令（仅供观察，禁止归因）')
    for item in timeouts:
        detail = '输入未通过验证，不采计事件'
        if item['partial_event_count'] is not None:
            names = json.dumps(item['incomplete_tests'], ensure_ascii=False)
            detail = (f"{item['timeout']} 秒，合法事件 {item['partial_event_count']} 条，"
                      f"测试观察 {item['observation_count']} 条，未闭合测试：{names}")
        lines.append(f"- {item['part']}/{item['command']}：{detail}。原始工件 {item['artifact']}："
                     f"{item['command_file']}、{item['log_file']}、{item['jsonl_file']}")
    (REPORT / '诊断初报.md').write_text('\n\n'.join(lines) + '\n')
    summary('\n\n'.join(lines))
    return data['evidence_complete']


if __name__ == '__main__':
    command = sys.argv[1]
    try:
        if {'measure': measure, 'receipt': receipt, 'compare': compare}[command]() is False:
            sys.exit(2)  # controlled incomplete-evidence result, never a green job
    except Exception:
        directory = REPORT if command == 'compare' else RAW
        directory.mkdir(parents=True, exist_ok=True)
        (directory / 'execution-error.log').write_text(traceback.format_exc())
        if command == 'compare' and not (REPORT / 'base-head-summary.json').exists():
            save(REPORT / 'base-head-summary.json', dict(pins=PINS, evidence_complete=False,
                                                         cause='see execution-error.log; no verdict'))
        raise
