"""PR5 diagnostics: Dart JSONL accounting and exact case identity (standard library)."""
import hashlib
import json
import re
from bisect import bisect_right
from collections import Counter, defaultdict
from pathlib import Path


# A header can include a wrapped Pixel marker. A standalone marker starts a new
# (pathless) error; never borrow a field from the next error or another test.
GOLDEN = re.compile(
    r'(?P<header>\bGolden\b(?:\s*"(?P<name>[^"\r\n]*)"\s*:'
    r'|(?=\s*["\':]|[^\n]{0,70}\b(?:fail\w*|error|mismatch|missing|exception|invalid)\b)))'
    r'(?:\s*Pixel\s+test\s+failed)?'
    r'|Could\s+not\s+be\s+compared\s+against\s+non-existent\s+file:\s*"(?P<missing>[^"\r\n]*)"'
    r'|\bPixel\s+test\b', re.I)
PIXEL = re.compile(r'Pixel\s+test\s+failed,\s*(\d{1,3}(?:\.\d+)?)%,\s*(\d{1,18})px\s+diff\s+detected\.', re.I)
SIZE = re.compile(r'Pixel\s+test\s+failed,\s*image\s+sizes\s+do\s+not\s+match\.\s*'
                  r'Master\s+Image:\s*(\d{1,9})\s*[x×]\s*(\d{1,9})\s*'
                  r'Test\s+Image:\s*(\d{1,9})\s*[x×]\s*(\d{1,9})\b(?!\.\d)', re.I)
ORPHAN = re.compile(r'\b(?:matchesGoldenFile|GoldenFileComparator)\b|image sizes do not match|'
                    r'px\s+diff\s+detected|non-existent file:', re.I)
DESCRIPTION = re.compile(r'The test description was:[ \t]*(?:\r?\n[ \t]+)?[^\r\n]*|^#\d+ [^\n]*', re.M)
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


def golden_errors(messages, test_name):
    """Scan one test ID only, including continuations split across print events."""
    text = '\n'.join(m for _, _, m, _ in messages)
    # Test descriptions often contain 'golden'; keep original offsets and text.
    masked = DESCRIPTION.sub(lambda m: ' ' * len(m[0]), text)
    markers = list(GOLDEN.finditer(masked)) or list(ORPHAN.finditer(masked))
    if not markers:
        # A new comparator format may only mention Golden in an exception
        # or its stack. A plain print mentioning the tag is not an exception.
        for line, kind, message, stack in messages:
            if kind != 'error' and 'EXCEPTION CAUGHT BY' not in message:
                continue
            if (re.search(r'\bgolden\b', DESCRIPTION.sub('', message), re.I)
                    or re.search(r'MatchesGoldenFile|GoldenFileComparator|_goldens_io\.dart', stack)):
                yield dict(name='', line=line, message=message, raw_message=message, test_name=test_name,
                           kind='unknown', parser_status='PARSER_INCOMPLETE', percent='', pixels='')
        return
    offsets, offset = [], 0
    for _, _, message, _ in messages:
        offsets.append(offset)
        offset += len(message) + 1
    for index, match in enumerate(markers):
        line = messages[bisect_right(offsets, match.start()) - 1][0]
        stop = markers[index + 1].start() if index + 1 < len(markers) else len(text)
        raw = re.split(r'\n\s*(?:Failure feedback can be found|When the exception was thrown|#\d+ )',
                       text[match.start():stop], maxsplit=1)[0].rstrip()
        fields = match.groupdict()
        name = fields.get('name') or fields.get('missing') or ''
        detail = raw[len(fields.get('header') or ''):].strip()
        image = dict(name=name, line=line, message=detail, raw_message=raw, test_name=test_name,
                     kind='unknown', parser_status='PARSER_INCOMPLETE', percent='', pixels='')
        valid = bool(name.strip() and fields.get('name') and test_name.strip())
        size, diff = SIZE.match(detail), PIXEL.match(detail)
        if size:
            w, h, x, y = map(int, size.groups())
            image.update(kind='dimension', expected_size=[w, h], actual_size=[x, y])
            valid &= min(w, h, x, y) > 0 and (w, h) != (x, y)
        elif diff:
            image.update(kind='pixel', percent=diff[1], pixels=diff[2])
            valid &= float(diff[1]) <= 100 and int(diff[2]) > 0
        else:
            valid = False
            # Preserve partial values for auditing, not for attribution.
            if percent := re.search(r'([\d.]+)%', detail):
                image['percent'] = percent[1]
            if pixels := re.search(r'(\d+)px', detail):
                image['pixels'] = pixels[1]
        # A following error/print for this test is not part of the matched error.
        if matched := size or diff:
            image['message'] = matched[0]
            image['raw_message'] = raw[:len(raw) - len(detail) + matched.end()]
        if valid:
            image['parser_status'] = 'PARSED'
        yield image


def signals(messages, test_name=''):
    frames, first, first_line = [], '', 0
    for line, kind, message, stack in messages:
        frames.extend(f'{p}:{n}' for p, n in FRAME.findall(message + '\n' + stack))
        if not first and (kind == 'error' or 'EXCEPTION CAUGHT BY' in message or
                          message.startswith(('Pending timers:', 'Expected:', 'Golden "'))):
            text = re.sub(r'^═+╡[^\n]+\n', '', message.strip())
            text = re.sub('^The following [^\n]+:\n', '', text)
            text = re.split(r'When the exception was thrown|Failure feedback can be found|\n#\d+ ', text)[0]
            first, first_line = ' '.join(text.split())[:1200], line
    return dict(first=first, first_line=first_line, frames=list(dict.fromkeys(frames))[:10],
                images=list(golden_errors(messages, test_name)))


def _object(items):
    obj = dict(items)
    check(len(items) == len(obj), 'duplicate JSON key')
    return obj


def _invalid_constant(token):
    raise ValueError(f'invalid JSON constant: {token}')


def strict_json(text):
    value = json.loads(text, object_pairs_hook=_object, parse_constant=_invalid_constant)
    # An unpaired surrogate or an overflowing float must not break report serialization.
    json.dumps(value, ensure_ascii=False, allow_nan=False).encode('utf-8')
    return value


def _number(value):
    check(type(value) is int and value >= 0, 'invalid ID or count')
    return value


def _text(value):
    check(isinstance(value, str) and value.strip(), 'empty or invalid string')
    return value


def parse(path, targets, plan, exit_code, *, event_counts=None):
    """Keep recoverable events; only a consistent, closed stream can establish PASS."""
    suites, starts, ends, declared, final = {}, {}, {}, [], []
    messages = defaultdict(list)
    counts, occurrences, rows, problems = Counter(), Counter(), [], []
    groups, observed = {}, Counter()
    with Path(path).open('rb') as stream:
        for number, line in enumerate(stream, 1):
            try:
                text = line.decode('utf-8-sig' if number == 1 else 'utf-8')
                e = strict_json(text)
                kind = _text(e['type'])
                if 'time' in e:
                    _number(e['time'])
                check(not final, 'event after done')
                check((number == 1) == (kind == 'start'), 'missing or misplaced start')
                if kind == 'start':
                    pass
                elif kind == 'suite':
                    suite = e['suite']
                    i = _number(suite['id'])
                    check(i not in suites, 'duplicate suite')
                    _text(suite['path'])
                    _text(suite['platform'])
                    suites[i] = suite
                elif kind == 'allSuites':
                    declared.append(_number(e['count']))
                elif kind == 'group':
                    group = e['group']
                    target = normalized(suites[_number(group['suiteID'])]['path'])
                    check(isinstance(group['name'], str), 'invalid group name')
                    count = _number(group['testCount'])
                    if group['name'] in plan.get(target, []):
                        check(group['name'] not in groups, 'duplicate member group')
                        groups[group['name']] = count
                elif kind == 'testStart':
                    test = e['test']
                    i = _number(test['id'])
                    check(i not in starts and _number(test['suiteID']) in suites, 'bad testStart')
                    _text(test['name'])
                    meta = test.get('metadata', {})
                    check(isinstance(meta, dict) and type(meta.get('skip', False)) is bool, 'invalid metadata')
                    starts[i] = number, test
                elif kind in ('print', 'error'):
                    i = _number(e['testID'])
                    check(i in starts, 'unbound message')
                    message = _text(e['error']) if kind == 'error' else e['message']
                    stack = e.get('stackTrace', '')
                    check(isinstance(message, str) and isinstance(stack, str), 'invalid message')
                    messages[i].append((number, kind, message, stack))
                elif kind == 'testDone':
                    i = _number(e['testID'])
                    check(i in starts and i not in ends and e['result'] in ('success', 'error', 'failure')
                          and type(e['skipped']) is bool and type(e['hidden']) is bool, 'bad testDone')
                    ends[i] = number, e
                elif kind == 'done':
                    check(type(e['success']) is bool, 'unfinished or invalid done')
                    final.append(e['success'])
                elif kind == 'debug':
                    check(_number(e['suiteID']) in suites, 'unbound debug event')
                else:
                    raise ValueError('unknown event type')
                if event_counts is not None:
                    event_counts[kind] += 1
            except (ValueError, KeyError, TypeError, RecursionError) as error:
                problems.append(f'invalid JSONL at {number}: {error}')
    if declared != [len(suites)]:
        problems.append('suite count mismatch')
    incomplete_tests = [test['name'] for i, (_, test) in starts.items() if i not in ends]
    if not starts or incomplete_tests:
        problems.append('empty report or open test')
    stream_complete = not problems
    if Counter(targets) != Counter(normalized(s['path']) for s in suites.values()):
        problems.append('suite/target mismatch')
    # Start order, not completion order. Late errors override even hidden successes.
    for i, (begin, test) in starts.items():
        suite = suites[test['suiteID']]
        target = normalized(suite['path'])
        file, title, variant, load = identity(test, suite)
        end, event = ends.get(i, (0, {}))
        errors = [n for n, k, _, _ in messages[i] if k == 'error']
        raw = event.get('result', 'incomplete')
        status = 'INCOMPLETE' if not end else 'FAIL' if errors or raw in ('failure', 'error') else (
            'SKIP' if event['skipped'] else 'PASS')
        detail = signals(messages[i], test['name'])
        for image in detail['images']:
            if image['parser_status'] == 'PARSER_INCOMPLETE':
                problems.append(f'PARSER_INCOMPLETE: Golden at {image["line"]} for test {i}')
        if detail['images'] and status in ('PASS', 'SKIP'):
            problems.append(f'Golden error contradicts testDone at {end}')
            status = 'INCOMPLETE'
        if end and event['skipped'] != test.get('metadata', {}).get('skip', False):
            problems.append(f'contradictory skip at {begin}')
            stream_complete = False
        if event.get('hidden') and status == 'PASS' and exit_code is not None:
            counts['hidden_pass'] += 1
            continue
        if not load and not event.get('hidden'):
            observed[file] += 1
        if file != target and file not in plan.get(target, []):
            problems.append(f'unplanned member {file} in {target}')
        counts[status] += 1
        occurrences[file, title, variant] += 1
        rows.append(dict(file=file, title=title, variant=variant, occurrence=occurrences[file, title, variant],
                         target=target, load=load, id=i, begin=begin, end=end, errors=errors,
                         raw=raw, status=status, hidden=event.get('hidden', False),
                         skip_reason=(test.get('metadata') or {}).get('skipReason'),
                         **detail))
    if (len(final) != 1 or final[0] is not (not counts['FAIL']) or type(exit_code) is not int
            or exit_code != int(bool(counts['FAIL']))):
        problems.append('missing or contradictory done/exit status')
        stream_complete = False
    # Load failures are evidence, not a pass for each unexecuted member of the suite.
    failed_loads = {r['target'] for r in rows if r['load'] and r['status'] == 'FAIL'}
    problems.extend(f'load blocked: {t}' for t in sorted(failed_loads))
    unreached = []
    for t in targets:
        for f in plan.get(t, [t]):
            if t in failed_loads or (f != t and f not in groups) or observed[f] < groups.get(f, 1):
                unreached.append(f)
                if t not in failed_loads:
                    problems.append(f'unaccounted member: {f}')
    if not rows:
        problems.append('no visible test outcomes')
    if not stream_complete:
        # A missing tail could contain a late error even for a closed test.
        for row in rows:
            if row['status'] == 'PASS':
                row['status'] = 'INCOMPLETE'
                counts['INCOMPLETE'] += 1
        counts.pop('PASS', None)
        counts.pop('hidden_pass', None)
    return rows, dict(counts=dict(counts), suites=len(suites), done=final, unreached=unreached,
                      stream_complete=stream_complete, evidence_complete=not problems,
                      incomplete_tests=incomplete_tests,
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
    if not complete or any('INCOMPLETE' in states for states in pair):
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
