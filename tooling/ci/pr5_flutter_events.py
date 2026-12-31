"""PR5 diagnostics: Dart JSONL accounting and exact case identity (standard library)."""
import hashlib
import json
import re
from collections import Counter, defaultdict
from pathlib import Path


GOLDEN = re.compile(r'(?:Golden "([^"]+)":|Could not be compared against non-existent file: "([^"]+)")([^\n]*)')
PERCENT = re.compile(r'([\d.]+)%, (\d+)px')
MEMBER = re.compile(r'^(test/.*?_test\.dart) (.*)$', re.S)
FRAME = re.compile(r'(?:/app/|package:dsh_app/)([^\s():]+\.dart):(\d+)')


def check(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def normalized(path):
    return path.replace('\\', '/').rsplit('/app/', 1)[-1].removeprefix('./').removeprefix('app/')


def identity(test, suite):
    path = normalized(suite['path'])
    title = test['name']
    loading = title.startswith('loading ') and normalized(title[8:]) == path
    if loading:
        title = 'loading ' + path
    elif path.startswith('test/_bundles/') and (match := MEMBER.match(title)):
        path, title = match.groups()
    # Brightness, language and viewport strings in the full title are not normalized.
    variant = [suite['platform']]
    for obj in (suite, test, test.get('metadata') or {}):
        for field in ('variant', 'variants', 'locale', 'brightness', 'device', 'platformVariant'):
            if field in obj:
                variant.append(field + '=' + json.dumps(obj[field], sort_keys=True))
    return path, title, '|'.join(variant), loading


def signals(messages):
    images, frames, first, first_line = {}, [], '', 0
    for line, kind, message, stack in messages:
        for match in GOLDEN.finditer(message):
            name = match[1] or match[2]
            pct = PERCENT.search(match[3])
            images.setdefault(name, dict(name=name, line=line, message=match[3].strip(),
                                         percent=pct[1] if pct else '', pixels=pct[2] if pct else ''))
        frames.extend(f'{p}:{n}' for p, n in FRAME.findall(message + '\n' + stack))
        if not first and (kind == 'error' or 'EXCEPTION CAUGHT BY' in message or
                          message.startswith(('Pending timers:', 'Expected:', 'Golden "'))):
            text = re.sub(r'^═+╡[^\n]+\n', '', message.strip())
            text = re.sub('^The following [^\n]+:\n', '', text)
            text = re.split(r'When the exception was thrown|Failure feedback can be found|\n#\d+ ', text)[0]
            first, first_line = ' '.join(text.split())[:1200], line
    return dict(first=first, first_line=first_line, frames=list(dict.fromkeys(frames))[:10],
                images=list(images.values()))


def parse(path, targets, plan, exit_code):
    """Never infer a successful test from its absence, a log line or a later retry."""
    suites, starts, ends, declared, final = {}, {}, {}, [], []
    messages = defaultdict(list)
    counts, occurrences, rows, problems = Counter(), Counter(), [], []
    groups, observed = {}, Counter()
    with Path(path).open(encoding='utf-8-sig') as stream:
        for number, line in enumerate(stream, 1):
            e = json.loads(line)
            kind = e['type']
            check(not final, f'event after done at {number}')
            if number == 1:
                check(kind == 'start', 'missing start event')
            if kind == 'suite':
                suite = e['suite']
                check(suite['id'] not in suites, f'duplicate suite at {number}')
                suites[suite['id']] = suite
            elif kind == 'allSuites':
                declared.append(e['count'])
            elif kind == 'group':
                group = e['group']
                target = normalized(suites[group['suiteID']]['path'])
                if group['name'] in plan.get(target, []):
                    groups[group['name']] = group['testCount']
            elif kind == 'testStart':
                test = e['test']
                check(test['id'] not in starts and test['suiteID'] in suites, f'bad start at {number}')
                starts[test['id']] = number, test
            elif kind in ('print', 'error'):
                messages[e.get('testID')].append((number, kind, e.get('message') or e.get('error') or '',
                                                   e.get('stackTrace') or ''))
            elif kind == 'testDone':
                i = e['testID']
                check(i in starts and i not in ends and e['result'] in ('success', 'error', 'failure'),
                      f'bad testDone at {number}')
                ends[i] = number, e
            elif kind == 'done':
                final.append(e['success'])
    if declared != [len(suites)] or Counter(targets) != Counter(normalized(s['path']) for s in suites.values()):
        problems.append('suite/target mismatch')
    if not starts or starts.keys() != ends.keys():
        problems.append('empty report or open test')
    if any(k not in starts and any(m[1] == 'error' for m in v) for k, v in messages.items()):
        problems.append('unbound error event')
    # Start order, not completion order. Late errors override even hidden successes.
    for i, (begin, test) in starts.items():
        suite = suites[test['suiteID']]
        target = normalized(suite['path'])
        file, title, variant, load = identity(test, suite)
        end, event = ends.get(i, (0, {}))
        errors = [n for n, k, _, _ in messages[i] if k == 'error']
        raw = event.get('result', 'incomplete')
        status = 'FAIL' if errors or raw in ('failure', 'error') else (
            'INCOMPLETE' if not end else 'SKIP' if event['skipped'] else 'PASS')
        if event.get('hidden') and status == 'PASS':
            counts['hidden_pass'] += 1
            continue
        if not load and not event.get('hidden'):
            observed[file] += 1
        if file != target and file not in plan.get(target, []):
            problems.append(f'unplanned member {file} in {target}')
        if status == 'SKIP' and not test.get('metadata', {}).get('skip'):
            problems.append(f'unexplained skip at {begin}')
        counts[status] += 1
        occurrences[file, title, variant] += 1
        rows.append(dict(file=file, title=title, variant=variant, occurrence=occurrences[file, title, variant],
                         target=target, load=load, id=i, begin=begin, end=end, errors=errors,
                         raw=raw, status=status, hidden=event.get('hidden', False),
                         skip_reason=(test.get('metadata') or {}).get('skipReason'),
                         **signals(messages[i] if status == 'FAIL' else [])))
    if len(final) != 1 or final[0] is not (not counts['FAIL']) or exit_code != int(bool(counts['FAIL'])):
        problems.append('missing or contradictory done/exit status')
    # Load failures are evidence, not a pass for each unexecuted member of the suite.
    failed_loads = {r['target'] for r in rows if r['load'] and r['status'] == 'FAIL'}
    unreached = []
    for t in targets:
        for f in plan.get(t, [t]):
            if t in failed_loads or (f != t and f not in groups) or observed[f] < groups.get(f, 0):
                unreached.append(f)
                if t not in failed_loads:
                    problems.append(f'unaccounted member: {f}')
    return rows, dict(counts=dict(counts), suites=len(suites), done=final, unreached=unreached,
                      problems=problems, sha256=digest(path), exit=exit_code)


def case_key(row):
    return tuple(row[k] for k in ('file', 'title', 'variant', 'occurrence'))


def classify(pair, mismatch, only, complete):
    """pair: per-side primary, repeat1..3, focused. Only failure-bearing rows need a verdict."""
    b, h = pair
    if not any('FAIL' in states for states in pair):
        return '', ''
    if mismatch:
        return 'ENV_MISMATCH', 'environment fingerprints differ'
    if not complete:
        return '', 'incomplete execution or ambiguous identity'
    for states in pair:
        if {'PASS', 'FAIL'} <= set(states[1:4]):
            return 'FLAKY', 'isolated repeats disagree'
    for states in pair:
        if {'PASS', 'FAIL'} <= set(states):
            return 'FLAKY', 'mode-dependent: full / isolated / focused disagree'
    if only:
        return only, 'present on only one side of complete inventory'
    decisions = {('FAIL', 'FAIL'): 'BASELINE_FAILURE', ('PASS', 'FAIL'): 'HEAD_REGRESSION',
                 ('FAIL', 'PASS'): 'HEAD_FIXED'}
    verdict = decisions.get((b[0], h[0]))
    if verdict:
        return verdict, 'primary outcomes; no observed reversal'
    if '-' in (b[0], h[0]) and 'SKIP' not in (b[0], h[0]) and all(
            len(set(s[1:4])) == 1 and s[1] in ('PASS', 'FAIL') for s in pair):
        verdict = decisions.get((b[1], h[1]))
        if verdict:
            return verdict, 'isolated evidence only: both sides observed 3/3; missing primary not imputed'
    return '', 'skip, failed load or missing primary; no success inferred'
