"""PR #5 exact-SHA diagnostic runner. Invoked at the workflow workspace root.

measure: raw/ contains each attempt and its system/checkout/inventory records.
receipt: index/ carries the failed-member list and raw archive ID + SHA-256.
compare: replay downloaded artifacts from inputs/ into report/; no Flutter needed.
"""
import csv
import json
import os
import platform
import re
import subprocess
import sys
import traceback
from collections import Counter, defaultdict
from pathlib import Path
from urllib.parse import unquote

from pr5_flutter_events import case_key, check, classify, digest, parse

ROOT = Path.cwd()
RAW = ROOT / 'raw'
REPORT = ROOT / 'report'
APP = ROOT / 'subject/app'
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


def save(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, sort_keys=True, ensure_ascii=False, indent=2) + '\n')


def load(path):
    return json.loads(path.read_text())


def summary(text):
    print(text)
    if 'GITHUB_STEP_SUMMARY' in ENV:
        with open(ENV['GITHUB_STEP_SUMMARY'], 'a') as stream:
            print(text, file=stream)


def output(*args, cwd=APP):
    return subprocess.check_output(args, cwd=cwd, text=True, stderr=subprocess.STDOUT).strip()


def git(path, expr):
    return output('git', 'rev-parse', expr, cwd=path)


def verify_env(meta):
    side, fp = meta['side'], meta['environment']
    check((meta['commit'], meta['tree']) == PINS[side], 'wrong subject SHA/tree')
    check(meta['tool'] == ENV['GITHUB_SHA'], 'wrong diagnostic SHA')
    check(meta['run'] == ENV['RUN_KEY'], 'wrong attempt')
    check(fp['lock'] == LOCK and fp['os'] == ['ubuntu', '24.04'] and fp['arch'] == 'x86_64', 'OS/lock')
    check(fp['image'] and fp['image_version'] and fp['fonts'] and 'NotoSansCJK' in fp['matched'], 'image/fonts')
    check(fp['locale'] == ['C.UTF-8', 'C.UTF-8', 'Asia/Shanghai'], 'locale')
    check(fp['flutter']['frameworkVersion'] == '3.50.1' and fp['flutter']['dartSdkVersion'] == '3.14.0'
          and re.search(r'Dart SDK version: 3\.14\.0\b', fp['dart'])
          and re.search(r'version "21[.\"]', fp['java']), 'toolchain')


def environment(side, shard):
    os_info = platform.freedesktop_os_release()
    font = output('fc-match', '-f', '%{file}', 'Noto Sans CJK SC')
    fonts = {str(p): digest(p) for p in sorted(Path(font).parent.glob('*CJK*')) if p.is_file()}
    check(font in fonts and str(Path(font).parent) == ENV['DSH_TEST_FONT_DIR'], 'font path')
    # Warm up first: Flutter's first-use banner must not pollute the machine JSON.
    version = output('flutter', '--version')
    flutter = json.loads(output('flutter', '--version', '--machine'))
    fp = dict(os=[os_info['ID'], os_info['VERSION_ID']], arch=platform.machine(),
              image=ENV['ImageOS'], image_version=ENV['ImageVersion'], kernel=output('uname', '-sr'),
              locale=[ENV[k] for k in ('LANG', 'LC_ALL', 'TZ')], locale_dump=output('locale'),
              fonts=fonts, matched=font, lock=digest(APP / 'pubspec.lock'),
              flutter={k: flutter[k] for k in ('frameworkVersion', 'frameworkRevision', 'engineRevision',
                                               'dartSdkVersion', 'channel')},
              dart=output('dart', '--version'), java=output('java', '-version'),
              python=output('python3', '--version'),
              packages=output('dpkg-query', '-W', 'fonts-noto-cjk', 'fonts-noto-cjk-extra', 'python3-pil'),
              planner=digest(APP / 'tool/bundle_tests.py'), helper=digest(APP / 'test/support/bundle.dart'))
    meta = dict(side=side, shard=shard, run=ENV['RUN_KEY'], part=ENV['PART'],
                commit=git(APP, 'HEAD'), tree=git(APP, 'HEAD^{tree}'), tool=git(TOOL, 'HEAD'),
                tool_tree=git(TOOL, 'HEAD^{tree}'), environment=fp, flutter_version=version,
                system=os_info, uname=output('uname', '-a'))
    save(RAW / 'environment.json', meta)
    verify_env(meta)


def run(name, args, split=False, timeout=600):
    """Keep the original combined stdout/stderr; planner stdout is a separate input."""
    log = RAW / (name + '.log')
    with log.open('wb') as stream:
        result = subprocess.run(args, cwd=APP, stdout=subprocess.PIPE if split else stream,
                                stderr=stream if split else subprocess.STDOUT, timeout=timeout)
    save(RAW / (name + '-command.json'), dict(argv=args, exit=result.returncode, log_sha256=digest(log)))
    if split:
        (RAW / (name + '.txt')).write_bytes(result.stdout)
    return result.returncode


def inventory(shard):
    sys.path.insert(0, str(APP / 'tool'))
    import bundle_tests as planner
    solo, bundles = planner.plan()
    plan = {str(p): list(map(str, members)) for p, _, members in bundles}
    plan.update({str(p): [str(p)] for p in solo})
    files = [f for members in plan.values() for f in members]
    check(Counter(files) == Counter(str(p) for p in Path('test').rglob('*_test.dart')
                                    if planner.OUT not in p.parents), 'inventory does not cover test files')
    check(len(files) == len(set(files)), 'duplicate member')
    check(run('targets', ['python3', 'tool/bundle_tests.py', '--shard', f'{shard}/4'], True) == 0, 'planner')
    targets = (RAW / 'targets.txt').read_text().splitlines()
    check(targets and len(set(targets)) == len(targets) and set(targets) <= plan.keys(), 'shard targets')
    for target in targets:
        if target.startswith('test/_bundles/'):
            check(planner.MEMBER.findall(Path(target).read_text()) == plan[target], 'bundle membership')
    manifest = dict(plan=plan, targets=targets, files={f: digest(f) for f in files},
                    counts=dict(files=len(files), bundles=len(bundles), solo=len(solo), shards=4))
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
                check(prefix not in used, 'ambiguous Golden output overwritten within invocation')
                used.add(prefix)
                item['baseline'] = store_image(baseline)
                for kind in ('masterImage', 'testImage', 'isolatedDiff', 'maskedDiff'):
                    item[kind] = fresh.get(Path(f'{prefix}_{kind}.png'), '')
                check(item['masterImage'] and item['testImage'], 'missing fresh Flutter output')
                if 'image sizes do not match' in image['message']:
                    dest = RAW / 'golden' / f'{name}-{row["id"]}-{image["line"]}-union.png'
                    item['union_percent'] = dimension_diff(RAW / item['masterImage'], RAW / item['testImage'], dest)
                    item['union_mask'] = str(dest.relative_to(RAW))
                    item['percent'] = '100 (Flutter dimension mismatch; not a pixel ratio)'
                else:
                    check(item['percent'] and item['isolatedDiff'], 'missing Flutter percentage or pixel diff')
            except (ValueError, OSError) as error:
                item['problem'] = str(error)
                problems.append(f'{name}: {prefix}: {error}')
            linked.append(item)
    save(RAW / (name + '-goldens.json'), linked)


def invocation(name, targets, plan, failed):
    before = snapshot()
    path = RAW / (name + '.jsonl')
    (RAW / (name + '-targets.txt')).write_text(''.join(t + '\n' for t in targets))
    code = run(name, ['flutter', 'test', '--no-pub', '--reporter', 'expanded', '--file-reporter',
                      f'json:{path}', *targets], timeout=600 if name == 'focused' else 4800 if name == 'primary' else 1700)
    if failed is not None and code and path.is_file():
        select = name + '-failed'
        rc = run(select, ['python3', 'tool/bundle_tests.py', '--failed', str(path)], True)
        if rc == 0:
            failed.update((RAW / (select + '.txt')).read_text().splitlines())
    rows, health = parse(path, targets, plan, code)
    save(RAW / (name + '-stats.json'), health)
    issues = list(health['problems'])
    if failed is not None and code and rc != 0:
        issues.append(f'{name} --failed aborted')
    capture(name, before, rows, issues)
    summary(f'{name}: tests {health["counts"]}, exit={code}, unreached={len(health["unreached"])}')
    return issues


def input_dir(kind, part):
    return ROOT / 'inputs' / f'{ENV["RUN_KEY"]}-{kind}-{part}'


def parts(phase):
    return [f'{phase}-{side}-{n}' for side in PINS for n in range(4)]


def selection():
    union = set()
    for part in parts('primary'):
        rec = load(input_dir('index', part) / 'receipt.json')
        check(rec['part'] == part and rec['run'] == ENV['RUN_KEY'] and rec['tool'] == ENV['GITHUB_SHA'], part)
        union.update(rec['failed'])
    return union


def measure():
    phase, side, number = ENV['PART'].split('-')
    shard = int(number)
    os.chdir(APP)
    environment(side, shard)
    check(run('pub', ['flutter', 'pub', 'get', '--enforce-lockfile']) == 0, 'pub failed')
    check(digest('pubspec.lock') == LOCK, 'lock changed')
    check(run('planner', ['python3', '-m', 'unittest', 'discover', '-s', 'tool', '-p', 'test_bundle_tests.py', '-v']) == 0,
          'planner self-test')
    if shard == 0 and phase == 'primary':
        objects = output('git', 'ls-tree', '-r', 'HEAD', '--', 'lib', 'assets/skills/dsh-go-ui')
        save(RAW / 'sources.json', {p: info.split()[2] for info, p in
                                    (line.split('\t', 1) for line in objects.splitlines())})
    inv = inventory(shard)
    mine = {f for target in inv['targets'] for f in inv['plan'][target]}
    failed, problems = set(), []
    if phase == 'primary':
        commands = [('focused', FOCUSED[shard]), ('primary', inv['targets'])]
    else:
        union = selection()
        chosen = sorted(union & mine)
        save(RAW / 'selection.json', dict(union=sorted(union), chosen=chosen))
        commands = [(n, chosen) for n in ATTEMPTS[1:4]] if chosen else []
    for name, targets in commands:
        try:
            problems.extend(invocation(name, targets, inv['plan'], failed if phase == 'primary' else None))
        except Exception:
            problems.append(traceback.format_exc())
            # Preserve images on reporter or process failure too.
            save(RAW / (name + '-emergency.json'), {str(p): store_image(p) for p in snapshot()})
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
    save(ROOT / 'index/receipt.json', rec)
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


def verify_archive(part):
    raw = input_dir('raw', part)
    rec = load(input_dir('index', part) / 'receipt.json')
    phase, side, number = part.split('-')
    check(rec['part'] == part and rec['run'] == ENV['RUN_KEY'] and rec['tool'] == ENV['GITHUB_SHA'], 'receipt')
    check(rec['id'].isdigit() and re.fullmatch('[0-9a-f]{64}', rec['sha256']), 'invalid receipt')
    check({str(p.relative_to(raw)) for p in raw.rglob('*') if p.is_file()} == rec['files'].keys(),
          f'unlisted or absent archive member {part}')
    for file, sha in rec['files'].items():
        path = raw / file
        check(path.resolve().is_relative_to(raw) and digest(path) == sha, f'corrupt {part}/{file}')
    meta = load(raw / 'environment.json')
    check(meta['part'] == part and meta['side'] == side and meta['shard'] == int(number), 'wrong job')
    verify_env(meta)
    inv = load(raw / 'inventory.json')
    result = load(raw / 'result.json')
    check(result['failed'] == rec['failed'] and result['problems'] == rec['problems'], 'selection receipt')
    for cmd in ('pub', 'planner', 'targets'):
        check(load(raw / (cmd + '-command.json'))['exit'] == 0, f'{part}: {cmd}')
    check(inv['targets'] == (raw / 'targets.txt').read_text().splitlines(), 'planner output mismatch')
    return raw, rec, meta, inv, result


def replay(raw, name, targets, plan):
    cmd = load(raw / (name + '-command.json'))
    args = cmd['argv']
    check(args[:6] == ['flutter', 'test', '--no-pub', '--reporter', 'expanded', '--file-reporter']
          and args[6].endswith('/' + name + '.jsonl') and args[7:] == targets, 'command mismatch')
    log = raw / (name + '.log')
    check(log.stat().st_size and digest(log) == cmd['log_sha256'], 'missing or damaged test log')
    rows, stats = parse(raw / (name + '.jsonl'), targets, plan, cmd['exit'])
    check(stats == load(raw / (name + '-stats.json')), 'reporter replay mismatch')
    gold = load(raw / (name + '-goldens.json'))
    expected = Counter((case_key(r), image['name']) for r in rows for image in r['images'])
    check(expected == Counter((tuple(item['key']), item['name']) for item in gold), 'missing Golden index')
    return rows, stats, gold


def collect():
    observations = defaultdict(dict)
    manifests, meta, artifacts, stats, goldens, errors = {}, {}, {}, {}, [], []
    union = selection()
    coverage = defaultdict(Counter)
    repeated = defaultdict(Counter)
    for part in parts('primary') + parts('repeat'):
        phase, side, number = part.split('-')
        raw, rec, meta[part], inv, result = verify_archive(part)
        errors.extend(f'{part}: {p}' for p in result['problems'])
        artifacts[part] = dict(id=rec['id'], sha256=rec['sha256'], name=raw.name)
        inventory = manifests.setdefault(side, inv)
        check(inv['plan'] == inventory['plan'] and inv['files'] == inventory['files'], 'inventory drift')
        mine = {f for t in inv['targets'] for f in inv['plan'][t]}
        if phase == 'primary':
            coverage[side].update(inv['targets'])
            required = {'primary': inv['targets'], 'focused': FOCUSED[int(number)]}
            check(set(rec['failed']) <= inv['files'].keys(), 'unknown failed member')
        else:
            check(inv == load(input_dir('raw', f'primary-{side}-{number}') / 'inventory.json'),
                  'different plan on isolated runner')
            chosen = sorted(mine & union)
            check(load(raw / 'selection.json') == dict(union=sorted(union), chosen=chosen), 'missing repeat members')
            repeated[side].update(chosen)
            required = {name: chosen for name in ATTEMPTS[1:4]} if chosen else {}
        check(set(result['attempts']) == set(required), 'missing invocation')
        for name, targets in required.items():
            rows, health, images = replay(raw, name, targets, inv['plan'])
            stats[part + '/' + name] = health
            for row in rows:
                key = case_key(row)
                check(key not in observations[side, name], f'duplicate key {key}')
                if phase == 'primary' and row['status'] == 'FAIL':
                    needed = inv['plan'].get(row['file'], [row['file']])
                    check(set(needed) <= set(rec['failed']), 'failure missing from isolated reruns')
                row.update(part=part, artifact=rec['id'], event=f'{name}.jsonl:L{row["begin"]}-L{row["end"]}')
                observations[side, name][key] = row
            for image in images:
                goldens.append(dict(part=part, artifact=rec['id'], side=side, **image))
    for side, inv in manifests.items():
        check(coverage[side] == Counter(inv['plan'].keys()), f'{side} incomplete shard coverage')
        check(repeated[side] == Counter(union & inv['files'].keys()), f'{side} incomplete repeat coverage')
    check(len({a['id'] for a in artifacts.values()}) == 16, 'duplicate raw receipt')
    return observations, manifests, meta, artifacts, stats, goldens, errors, union


def matrix(obs, inventories, mismatch, union):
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
        for side in PINS:
            states = []
            for name in ATTEMPTS:
                row = obs[side, name].get(key)
                states.append(row['status'] if row else '-')
                col = side + '_' + name
                record[col] = states[-1]
                if row:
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
        category, reason = classify(pair, mismatch, only, complete)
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
    fingerprints = [m['environment'] for m in meta.values()]
    drift = [field for field, v in fingerprints[0].items() if any(fp[field] != v for fp in fingerprints)]
    rows, files = matrix(obs, inv, bool(drift), union)
    sources = [load(input_dir('raw', 'primary-' + s + '-0') / 'sources.json') for s in PINS]
    changes = {p: [src.get(p) for src in sources] for p in sorted(sources[0].keys() | sources[1].keys())
               if sources[0].get(p) != sources[1].get(p)}
    save(REPORT / 'golden/source-delta.json', changes)
    for image in goldens:
        path = image['key'][0]
        groups = GROUPS.get(path, '')
        area = path.split('/')[1]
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
    categories = ('BASELINE_FAILURE', 'HEAD_REGRESSION', 'HEAD_FIXED', 'FLAKY', 'HEAD_ONLY_TEST',
                  'BASE_ONLY_TEST', 'ENV_MISMATCH')
    def count(subset):
        c = Counter(r['category'] or 'unresolved' for r in subset)
        return {k: c[k] for k in (*categories, 'unresolved')}
    primary = [r for r in failures if r['primary_failure']]
    head = [r for r in primary if r['head_primary'] == 'FAIL']
    data = dict(pins=PINS, diagnostic_sha=ENV['GITHUB_SHA'], run_id=ENV['GITHUB_RUN_ID'],
                attempt=ENV['GITHUB_RUN_ATTEMPT'], artifacts=artifacts, inventory={s: i['counts'] for s, i in inv.items()},
                evidence_complete=not errors and not drift, problems=errors, environment_differences=drift,
                primary_counts={s: dict(Counter(r['status'] for r in obs[s, 'primary'].values())) for s in PINS},
                all_observed_failures=count(failures), primary_union=count(primary), head_primary_failures=count(head),
                primary_golden=sum(r['primary_first_golden'] for r in primary),
                primary_non_golden=sum(not r['primary_first_golden'] for r in primary),
                additional_golden_signals=sum(r['golden'] and not r['primary_first_golden'] for r in primary),
                repeat_union=sorted(union), reported_test_failures=bool(failures), design_review='PENDING',
                pr_verdict='NOT_EVALUATED', stage2='BLOCKED_NOT_RUN (reference run 52950968021; out of scope)')
    save(REPORT / 'base-head-summary.json', data)
    lines = ['# PR #5 双版本诊断（自动证据，非验收）', '',
             f"运行 {data['run_id']} / 尝试 {data['attempt']}；工具 {data['diagnostic_sha']}",
             *(f'{s} {pin} / tree {tree}' for s, (pin, tree) in PINS.items()),
             f'环境差异字段：{drift}。执行证据问题：{errors}。', f"首跑：{data['primary_counts']}",
             f"HEAD 首跑失败分布：{count(head)}；两侧首跑失败并集：{count(primary)}。",
             f"含隔离及独立检查的失败并集：{count(failures)}。",
             '判定顺序：环境不一致、证据缺失、同模式波动、跨模式不一致、单侧、双侧首跑。',
             '仅重试失败不计首跑。缺失、加载中断及跳过不算成功。主类按完整标题键，改名不作相似匹配。',
             '原始事件位置见 observations.jsonl。图像路径相对对应原始工件；不同尺寸另给左上对齐并集掩码。',
             '需人工复核设计依据和源码，先处理加载与行为问题，禁止按比例更新 Golden。',
             '旧主门禁 52950968021 的 Stage 2 是 BLOCKED_NOT_RUN。本次没有运行或替代正式门禁。', '',
             '## 原始工件 ID / SHA-256', *(f"- {p}: {r['id']} / {r['sha256']}" for p, r in artifacts.items())]
    (REPORT / '诊断初报.md').write_text('\n\n'.join(lines) + '\n')
    summary('\n\n'.join(lines))
    check(data['evidence_complete'], 'incomplete or mismatched evidence; see summary')


if __name__ == '__main__':
    command = sys.argv[1]
    try:
        {'measure': measure, 'receipt': receipt, 'compare': compare}[command]()
    except Exception:
        directory = REPORT if command == 'compare' else RAW
        directory.mkdir(exist_ok=True)
        (directory / 'execution-error.log').write_text(traceback.format_exc())
        if command == 'compare' and not (REPORT / 'base-head-summary.json').exists():
            save(REPORT / 'base-head-summary.json', dict(pins=PINS, evidence_complete=False,
                                                         cause='see execution-error.log; no verdict'))
        raise
