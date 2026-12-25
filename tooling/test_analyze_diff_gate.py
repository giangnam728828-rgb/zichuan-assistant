import unittest
from pathlib import Path

from tooling.analyze_diff_gate import difference, parse_machine_output


class AnalyzeDiffGateTest(unittest.TestCase):
    def test_parser_records_path_line_severity_rule_and_message(self):
        root = Path("/workspace/head/app")
        output = (
            "WARNING|avoid_print|lib/main.dart|12|3|8|Avoid print in production code.\n"
            "INFO|prefer_const_constructors|lib/a.dart|2|1|4|Use const constructor.\n"
            "Analyzing app...\n"
        )
        found = parse_machine_output(output, root)
        self.assertEqual(len(found), 2)
        self.assertEqual(found[0], {
            "path": "lib/main.dart", "line": 12, "severity": "WARNING",
            "rule": "avoid_print", "message": "Avoid print in production code.",
            "column": 3, "length": 8,
        })

    def test_line_moves_do_not_create_new_issue(self):
        base = parse_machine_output(
            "WARNING|avoid_print|lib/main.dart|12|3|8|Avoid print.\n", Path("/base/app"))
        head = parse_machine_output(
            "WARNING|avoid_print|lib/main.dart|99|3|8|Avoid print.\n", Path("/head/app"))
        result = difference(base, head)
        self.assertEqual(result["added"], [])
        self.assertEqual(result["removed"], [])

    def test_new_error_and_warning_fail_categories_but_info_is_reported(self):
        base = []
        head = parse_machine_output(
            "ERROR|invalid_assignment|lib/a.dart|4|2|5|Bad assignment.\n"
            "WARNING|avoid_print|lib/b.dart|8|1|6|Avoid print.\n"
            "INFO|prefer_const_constructors|lib/c.dart|9|1|4|Use const.\n",
            Path("/head/app"),
        )
        result = difference(base, head)
        self.assertEqual(len(result["new_errors"]), 1)
        self.assertEqual(len(result["new_warnings"]), 1)
        self.assertEqual(len(result["new_infos"]), 1)

    def test_removed_baseline_issue_is_reported(self):
        base = parse_machine_output(
            "WARNING|avoid_print|lib/a.dart|1|1|4|Avoid print.\n", Path("/base/app"))
        result = difference(base, [])
        self.assertEqual(len(result["removed"]), 1)


if __name__ == "__main__":
    unittest.main(verbosity=2)
