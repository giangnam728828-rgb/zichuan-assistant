"""Offline DIAG-003 policy tests. No Flutter results or SDKs are generated here."""
import tempfile
import unittest
from copy import deepcopy
from pathlib import Path

import pr5_flutter_special as special
from pr5_flutter_events import parse


class SpecialTest(unittest.TestCase):
    def test_selection_and_budget(self):
        base, head = map(special.plan, ('base', 'head'))
        self.assertEqual(set(head) - set(base), {'regression'})
        self.assertEqual(len(base), 6)
        for name in (*special.SDK_TESTS, 'workspace', 'control'):
            self.assertEqual(base[name], head[name])
        for name in special.SDK_TESTS:
            self.assertEqual(base[name][1], [])
        self.assertEqual(sum(n for _, n in special.SDK_TESTS.values()), 61)
        self.assertEqual(head['workspace'][1], ['--plain-name', special.WORKSPACE])
        self.assertEqual(head['regression'][1], ['--plain-name', special.REGRESSION])
        self.assertGreater(special.BOUNDS['workspace'], 600)
        self.assertLess(special.BOUNDS['workspace'], 2200)
        for side, plan in [('base', base), ('head', head)]:
            self.assertEqual(plan['ready'][1], [f'--dart-define=DIAG_SIDE={side}'])

    def test_gate_requires_closure_and_direct_proof(self):
        # Truth table for the policy, not reporter records.
        expected = {s: dict.fromkeys(special.plan(s), 'PASS') for s in ('base', 'head')}
        for s in expected:
            expected[s]['control'] = 'FRAMEWORK_TIMEOUT'
        expected['base']['ready'] = 'TIMEOUT_REPRODUCED'
        expected['head']['ready'] = 'COMPLETED'
        self.assertTrue(special.ready_for_formal(expected))
        expected['base']['workspace'] = 'FRAMEWORK_TIMEOUT'
        self.assertTrue(special.ready_for_formal(expected))
        for side in expected:
            for name in expected[side]:
                for status in ('INCOMPLETE', 'TIMEOUT', 'SKIP', None):
                    other = deepcopy(expected)
                    if status:
                        other[side][name] = status
                    else:
                        del other[side][name]
                    self.assertFalse(special.ready_for_formal(other), (side, name, status))
        for side, name in [('base', 'ready'), ('head', 'ready'), ('head', 'regression'),
                           ('base', 'workspace'), ('head', 'workspace'), ('base', 'control')]:
            other = deepcopy(expected)
            other[side][name] = 'FAIL'
            self.assertFalse(special.ready_for_formal(other))

    def test_partial_stream_never_admits_a_finished_case(self):
        with tempfile.TemporaryDirectory() as tmp:
            stream = Path(tmp) / 'partial.jsonl'
            stream.write_bytes(b'{"type":"start"}\n{"type":"testSt')
            target = special.plan('base')['workspace'][0]
            for exit_code in (None, 0, 1):
                rows, health = parse(stream, [target], {}, exit_code)
                cmd = dict(jsonl_complete=health['stream_complete'], timed_out=exit_code is None, exit=exit_code)
                for name in special.plan('head'):
                    self.assertEqual(special.outcome('head', name, cmd, rows, health, stream), 'INCOMPLETE')

    def test_temporary_inputs_are_exclusive_and_removed_on_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp).resolve() / 'app'
            (app / 'test').mkdir(parents=True)
            for name, template in special.TEMPLATES.items():
                target = special.plan('base')[name][0]
                path = app / target
                with self.assertRaises(TimeoutError):
                    with special.temporary_test(app, app.parent, name, target):
                        self.assertEqual(path.read_bytes(), Path(__file__).with_name(template).read_bytes())
                        raise TimeoutError()
                self.assertFalse(path.exists())
                path.write_text('reserved')
                with self.assertRaises(FileExistsError), special.temporary_test(app, app.parent, name, target):
                    self.fail('overwrote existing test')
                self.assertEqual(path.read_text(), 'reserved')

    def test_unchanged_formal_limits_and_repeats(self):
        t = special.triage
        self.assertEqual(t.ATTEMPTS, ('primary', 'repeat1', 'repeat2', 'repeat3', 'focused'))
        repeat_limits = [t.limit('repeat1'), t.limit('repeat2'), t.limit('repeat3')]
        self.assertEqual(repeat_limits, [2200, 2200, 2200])
        self.assertLessEqual(sum(repeat_limits), 125 * 60)
        self.assertGreaterEqual(125 * 60 - sum(repeat_limits), 900)
        self.assertEqual(list(map(t.limit, t.ATTEMPTS)), [4800, *repeat_limits, 600])
        self.assertEqual(len(t.parts('primary') + t.parts('repeat')), 16)


if __name__ == '__main__':
    unittest.main()
