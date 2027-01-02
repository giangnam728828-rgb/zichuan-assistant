"""Offline tests; --replay COMPACT.zip verifies the archived, per-test excerpts only."""
import csv
import io
import json
import sys
import tempfile
import unittest
import zipfile
from collections import Counter
from pathlib import Path

from pr5_flutter_events import check, classify, digest, parse, signals


TARGET = 'test/example_test.dart'
TITLE = 'rendering\nChinese title 文字 (dark)'
PIXEL = 'Golden "goldens/a.png": Pixel test failed, 1.59%, 15300px diff detected.'
SIZE = ('Golden "goldens/components_dark.png": Pixel test failed, image sizes do not match.\n'
        'Master Image: 390 X 2100\nTest Image: 728 X 120')


def stream(*messages, success=False):
    return [dict(type='start'), dict(type='suite', suite=dict(id=0, path=TARGET, platform='vm')),
            dict(type='allSuites', count=1), dict(type='testStart', test=dict(id=1, suiteID=0, name=TITLE)),
            *(dict(type='print', testID=1, message=m) for m in messages),
            dict(type='testDone', testID=1, result='success' if success else 'failure', skipped=False, hidden=False),
            dict(type='done', success=success)]


class GoldenTest(unittest.TestCase):
    def report(self, events, code=1):
        data = b''.join((e if isinstance(e, bytes) else json.dumps(e).encode()) + b'\n' for e in events)
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'attempt.jsonl'
            path.write_bytes(data)
            rows, health = parse(path, [TARGET], {TARGET: [TARGET]}, code)
            self.assertEqual(health['sha256'], digest(path))
            self.assertEqual(health['evidence_complete'], not health['problems'])
            return rows, health

    def parsed(self, *messages):
        rows, health = self.report(stream(*messages))
        self.assertTrue(health['evidence_complete'], health)
        self.assertEqual(rows[0]['status'], 'FAIL')  # parsed failure, not a passing test
        images = rows[0]['images']
        self.assertTrue(images)
        for image in images:
            self.assertEqual(image['test_name'], TITLE)
            self.assertEqual(image['parser_status'], 'PARSED')
        return images

    def test_V07_single_line(self):
        image, = self.parsed(PIXEL)
        self.assertEqual((image['name'], image['percent'], image['pixels'], image['line']),
                         ('goldens/a.png', '1.59', '15300', 5))
        self.assertEqual(image['raw_message'], PIXEL)

    def test_V08_wrapped_and_split_print_events(self):
        wrapped = PIXEL.replace('%, ', '%,\n')
        for messages in [('Actual: FlutterError:<' + wrapped + '\n    Failure feedback can be found at ...>',),
                         tuple(wrapped.splitlines())]:
            with self.subTest(messages=messages):
                image, = self.parsed(*messages)
                self.assertEqual((image['percent'], image['pixels']), ('1.59', '15300'))
                self.assertEqual(image['raw_message'], wrapped)
                self.assertEqual(image['line'], 5)

    def test_V09_multiple_errors_including_repeated_path(self):
        other = PIXEL.replace('a.png', 'b.png').replace('15300', '12').replace('1.59', '0.02')
        images = self.parsed(PIXEL + '\n' + other, PIXEL)
        self.assertEqual([(i['name'], i['pixels'], i['line']) for i in images],
                         [('goldens/a.png', '15300', 5), ('goldens/b.png', '12', 5), ('goldens/a.png', '15300', 6)])
        rows, health = self.report(stream(PIXEL.split('15300')[0] + '\n' + other))
        self.assertFalse(health['evidence_complete'])
        first, second = rows[0]['images']
        self.assertEqual((first['parser_status'], first['pixels']), ('PARSER_INCOMPLETE', ''))
        self.assertEqual((second['parser_status'], second['pixels']), ('PARSED', '12'))

    def test_V10_missing_truncated_unknown_or_invalid(self):
        for message in (PIXEL.replace('1.59%, ', ''), PIXEL.replace('15300px', ''), PIXEL.split(': ')[1],
                        PIXEL.replace('goldens/a.png', ''), PIXEL[:14], PIXEL[:-8], PIXEL.replace('1.59', '101'),
                        'Golden "a.png": unsupported failure', 'Golden comparison failed unexpectedly',
                        'Could not be compared against non-existent file: "a.png"', 'image sizes do not match',
                        SIZE.split('Test Image:')[0], SIZE.replace('728 X 120', '390 X 2100')):
            with self.subTest(message=message):
                rows, health = self.report(stream(message))
                self.assertFalse(health['evidence_complete'])
                self.assertTrue(any('PARSER_INCOMPLETE' in p for p in health['problems']))
                self.assertEqual(rows[0]['images'][0]['parser_status'], 'PARSER_INCOMPLETE')
                self.assertNotEqual(rows[0]['status'], 'PASS')

    def test_V10_unknown_comparator_error_or_stack_blocks_evidence(self):
        for message, stack in [('Unable to read golden data', ''), ('Cannot compare', 'MatchesGoldenFile.matchAsync')]:
            events = stream()
            events.insert(4, dict(type='error', testID=1, error=message, stackTrace=stack))
            rows, health = self.report(events)
            self.assertFalse(health['evidence_complete'])
            self.assertEqual(rows[0]['images'][0]['parser_status'], 'PARSER_INCOMPLETE')

    def test_V10_dimension_mismatch_is_not_a_pixel_ratio(self):
        image, = self.parsed(SIZE)
        self.assertEqual((image['kind'], image['expected_size'], image['actual_size']),
                         ('dimension', [390, 2100], [728, 120]))
        self.assertEqual((image['percent'], image['pixels']), ('', ''))
        self.assertEqual(image['raw_message'], SIZE)

    def test_V10_error_cannot_become_hidden_or_visible_success(self):
        for message in [PIXEL, 'Golden "a.png": unknown output']:
            for hidden in [False, True]:
                events = stream(message, success=True)
                events[-2]['hidden'] = hidden
                rows, health = self.report(events, 0)
                self.assertFalse(health['evidence_complete'])
                self.assertEqual(rows[0]['status'], 'INCOMPLETE')
                self.assertNotIn('hidden_pass', health['counts'])

    def test_V05_closed_stream_and_description_not_a_golden_error(self):
        rows, health = self.report(stream('The test description was:\n  golden: preview', success=True), 0)
        self.assertTrue(health['evidence_complete'], health)
        self.assertEqual((rows[0]['status'], rows[0]['images']), ('PASS', []))

    def test_V10_dart_warning_and_normal_print_do_not_imply_failure(self):
        # Run 52950960489, shard 3, L1274: reporter metadata in a hidden loading test.
        warning = ("Warning: A tag was used that wasn't specified in dart_test.yaml.\n"
                   '  golden was used in:\n'
                   '    the test "test/plugins/plugin_load_status_widget_test.dart golden load diagnostics (zh_dark)"\n')
        events = stream('preparing golden images', success=True)
        events[3:3] = [dict(type='testStart', test=dict(id=2, suiteID=0, name='loading ' + TARGET)),
                       dict(type='print', testID=2, message=warning),
                       dict(type='testDone', testID=2, hidden=True, skipped=False, result='success')]
        rows, health = self.report(events, 0)
        self.assertTrue(health['evidence_complete'], health)
        self.assertEqual(health['counts'], {'hidden_pass': 1, 'PASS': 1})
        self.assertEqual(rows[0]['images'], [])

    def test_V05_load_blocked_is_not_complete_but_other_outcomes_survive(self):
        blocked = 'test/blocked_test.dart'
        events = stream(success=True)[:-1]
        events[2]['count'] = 2
        events.extend([dict(type='suite', suite=dict(id=3, path=blocked, platform='vm')),
                       dict(type='testStart', test=dict(id=4, suiteID=3, name='loading ' + blocked)),
                       dict(type='error', testID=4, error='Compile failed'),
                       dict(type='testDone', testID=4, result='error', hidden=True, skipped=False),
                       dict(type='done', success=False)])
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'attempt.jsonl'
            path.write_text(''.join(json.dumps(e) + '\n' for e in events))
            rows, health = parse(path, [TARGET, blocked], {}, 1)
        self.assertTrue(health['stream_complete'])
        self.assertFalse(health['evidence_complete'])
        self.assertEqual(health['unreached'], [blocked])
        self.assertEqual([r['status'] for r in rows], ['PASS', 'FAIL'])
        self.assertTrue(rows[1]['load'])

    def test_V05_truncated_tail_keeps_open_test_and_partial_error(self):
        events = stream(PIXEL)[:-2] + [dict(type='error', testID=1, error='interrupted'), b'{"type":"testDone"']
        rows, health = self.report(events, None)
        self.assertEqual(health['incomplete_tests'], [TITLE])
        self.assertFalse(health['evidence_complete'])
        self.assertEqual((rows[0]['status'], rows[0]['images'][0]['raw_message']), ('INCOMPLETE', PIXEL))
        self.assertNotIn('PASS', health['counts'])

    def test_V05_missing_invalid_duplicate_and_unbound_events_block_success(self):
        s = stream(success=True)
        for events in ([], s[1:], s[:-1], s[:-2] + s[-1:], s + s[-1:], s + [b'\xff'],
                       s[:-1] + [dict(type='done', success=None)], s[:-1] + [dict(type='done', success=1)],
                       s[:3] + [dict(s[3], test=dict(s[3]['test'], metadata={'skip': True})), *s[4:]],
                       s[:-2] + [dict(s[-2], skipped=0), s[-1]], s[:-2] + [dict(s[-2], result='bad'), s[-1]],
                       s[:-2] + [dict(s[-2], testID=True), s[-1]], s[:-2] + [s[-2], *s[-2:]],
                       *[s[:4] + [bad] + s[4:] for bad in [b'{', b'null', b'[]', b'{}', b'\xff',
                           b'{"type":"print","message":"\\ud800","testID":1}',
                           b'{"type":"print","message":"x","testID":42,"testID":1}',
                           dict(type='unexpected'), dict(type='error', testID=9, error='late'),
                           dict(type='print', testID=1, message=42), dict(type='start')]]):
            with self.subTest(events=events):
                rows, health = self.report(events, 0)
                self.assertFalse(health['evidence_complete'])
                self.assertNotIn('PASS', health['counts'])
                self.assertFalse(any(r['status'] == 'PASS' for r in rows))

    def test_V05_late_error_overrides_success(self):
        events = stream(success=True)[:-1] + [dict(type='error', testID=1, error='late'), dict(type='done', success=False)]
        rows, health = self.report(events)
        self.assertTrue(health['evidence_complete'])
        self.assertEqual((rows[0]['raw'], rows[0]['status']), ('success', 'FAIL'))
        self.assertEqual(classify((['PASS', 'INCOMPLETE'], ['FAIL']), False, '', True)[0], '')


def replay(path):
    """Cross-check real raw messages against existing independent index, not reconstructed JSONL."""
    sha = digest(path)
    check(sha == 'e6d93dfa0f0d88a395f732d7c7e15cd6a8bacbe9365d12a218a5d4dc9f65fba5', 'unexpected archive')
    with zipfile.ZipFile(path) as archive:
        def records(name):
            return csv.DictReader(io.StringIO(archive.read('evidence/' + name + '.csv').decode('utf-8-sig')))
        known = {(r['part'], r['attempt'], int(r['jsonl_line'])): r for r in records('golden-parser-issues')}
        check(len(known) == 16, 'unexpected historical issue count')
        contexts, counts, recovered, examples = {}, Counter(), [], {}
        for row in records('event-index'):
            file = row['context_file']
            if file not in contexts:
                contexts[file] = archive.read(file).decode().splitlines()
            lines = contexts[file][int(row['header_line']):int(row['last_line'])]
            numbers = map(int, row['origin_lines'].split(','))
            messages, name = [], None
            for n, line in zip(numbers, lines, strict=True):
                e = json.loads(line)
                if e['type'] == 'testStart':
                    check(e['test']['id'] == int(row['testID']), 'wrong start')
                    name = e['test']['name']
                elif e['type'] in ('print', 'error'):
                    check(e['testID'] == int(row['testID']), 'wrong event')
                    messages.append((n, e['type'], e.get('message', e.get('error')), e.get('stackTrace', '')))
            check(name, 'missing test name')
            counts['event_groups'] += 1
            images = signals(messages, name)['images']
            counts['multi_error_groups'] += int(len(images) > 1)
            for image in images:
                key = (row['part'], Path(row['member']).stem, image['line'])
                check(image['parser_status'] == 'PARSED', str(key))
                counts[image['kind']] += 1
                if key in known:
                    ref = known.pop(key)
                    check((image['name'], image['percent'], image['pixels']) ==
                          (ref['name'], ref['reported_pct'], ref['reported_px']), str(key))
                    check(name.endswith(json.loads(ref['test'])[1]), str(key))
                    recovered.append([*key, image['percent'], image['pixels']])
                    examples.setdefault('wrapped', dict(source=key, **image))
                if image['kind'] == 'dimension':
                    check((image['expected_size'], image['actual_size']) == ([390, 2100], [728, 120]), str(key))
                    examples.setdefault('dimension', dict(source=key, **image))
        check(not known and (counts['event_groups'], counts['pixel'], counts['dimension']) == (3052, 1981, 4),
              'incomplete replay')
        print(json.dumps(dict(run='52999032805', compact_sha256=sha, scope='event-index excerpts, not full streams',
                              counts=counts, matched_original_issues=len(recovered),
                              columns=['part', 'attempt', 'jsonl_line', 'percent', 'pixels'],
                              original_issues=recovered, examples=examples), ensure_ascii=False, indent=2))


if __name__ == '__main__':
    if sys.argv[1:2] == ['--replay']:
        replay(sys.argv[2])
    else:
        unittest.main()
