import unittest
from pathlib import Path

from tooling.analyze_diff_gate import difference, parse_machine_output


class AnalyzeDiffGateTest(unittest.TestCase):
    def test_parser_reads_dart_machine_fields_and_absolute_paths(self):
        root = Path("/workspace/head/app")
        output = (
            "WARNING|LINT|AVOID_PRINT|/workspace/head/app/lib/main.dart|12|3|8|Avoid print in production code.\n"
            "INFO|LINT|PREFER_CONST_CONSTRUCTORS|/workspace/head/app/lib/a.dart|2|1|4|Use const constructor.\n"
        )
        found = parse_machine_output(output, root)
        self.assertEqual(len(found), 2)
        self.assertEqual(found[0], {
            "path": "lib/main.dart", "line": 12, "severity": "WARNING",
            "type": "LINT", "rule": "avoid_print", "message": "Avoid print in production code.",
            "column": 3, "length": 8,
        })

    def test_parser_unescapes_pipe_in_machine_message(self):
        found = parse_machine_output(
            r"INFO|LINT|PREFER_CONST_CONSTRUCTORS|lib/a.dart|2|1|4|Prefer foo\|bar.\n",
            Path("/workspace/app"),
        )
        self.assertEqual(len(found), 1)
        self.assertEqual(found[0]["message"], "Prefer foo|bar.")

    def test_line_moves_do_not_create_new_issue(self):
        base = parse_machine_output(
            "WARNING|LINT|AVOID_PRINT|lib/main.dart|12|3|8|Avoid print.\n", Path("/base/app"))
        head = parse_machine_output(
            "WARNING|LINT|AVOID_PRINT|lib/main.dart|99|3|8|Avoid print.\n", Path("/head/app"))
        result = difference(base, head)
        self.assertEqual(result["added"], [])
        self.assertEqual(result["removed"], [])

    def test_new_error_and_warning_fail_categories_but_info_is_reported(self):
        base = []
        head = parse_machine_output(
            "ERROR|STATIC_WARNING|INVALID_ASSIGNMENT|lib/a.dart|4|2|5|Bad assignment.\n"
            "WARNING|LINT|AVOID_PRINT|lib/b.dart|8|1|6|Avoid print.\n"
            "INFO|LINT|PREFER_CONST_CONSTRUCTORS|lib/c.dart|9|1|4|Use const.\n",
            Path("/head/app"),
        )
        result = difference(base, head)
        self.assertEqual(len(result["new_errors"]), 1)
        self.assertEqual(len(result["new_warnings"]), 1)
        self.assertEqual(len(result["new_infos"]), 1)

    def test_removed_baseline_issue_is_reported(self):
        base = parse_machine_output(
            "WARNING|LINT|AVOID_PRINT|lib/a.dart|1|1|4|Avoid print.\n", Path("/base/app"))
        result = difference(base, [])
        self.assertEqual(len(result["removed"]), 1)


if __name__ == "__main__":
    unittest.main(verbosity=2)
