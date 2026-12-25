#!/usr/bin/env python3
"""Compare Flutter analyzer diagnostics against the pull-request base tree.

The analyzer's existing nonzero exit for baseline warnings is expected. This gate
captures and classifies diagnostics, then fails only when the PR adds errors or
warnings. Informational diagnostics remain visible in the machine-readable report.
"""
from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess
import sys


SEVERITIES = {"ERROR", "WARNING", "INFO"}


def normalize_message(message: str, root: Path) -> str:
    text = message.replace(str(root.resolve()), "<root>")
    return re.sub(r"\s+", " ", text).strip()


def split_machine_fields(raw: str) -> list[str]:
    """Split Dart analyzer's pipe-delimited format, honoring backslash escapes."""
    fields: list[str] = []
    current: list[str] = []
    escaped = False
    for char in raw:
        if escaped:
            current.append(char)
            escaped = False
        elif char == "\\\\":
            escaped = True
        elif char == "|":
            fields.append("".join(current))
            current = []
        else:
            current.append(char)
    if escaped:
        current.append("\\\\")
    fields.append("".join(current))
    return fields


def parse_machine_output(output: str, app_root: Path) -> list[dict]:
    diagnostics = []
    root = app_root.resolve()
    for raw in output.splitlines():
        fields = split_machine_fields(raw)
        # dart analyze --format=machine:
        # SEVERITY|TYPE|ERROR_CODE|FILE_PATH|LINE|COLUMN|LENGTH|ERROR_MESSAGE
        if len(fields) != 8 or fields[0].upper() not in SEVERITIES:
            continue
        severity, issue_type, rule, file_path, line, column, length, message = fields
        candidate = Path(file_path)
        if candidate.is_absolute():
            try:
                candidate = candidate.resolve().relative_to(root)
            except ValueError:
                candidate = Path(candidate.name)
        diagnostics.append({
            "path": candidate.as_posix(),
            "line": int(line) if line.isdigit() else None,
            "severity": severity.upper(),
            "type": issue_type or "(unspecified)",
            "rule": rule.lower() or "(unspecified)",
            "message": normalize_message(message, root),
            "column": int(column) if column.isdigit() else None,
            "length": int(length) if length.isdigit() else None,
        })
    return diagnostics


def diagnostic_key(item: dict) -> tuple[str, str, str, str]:
    # Line/column deliberately excluded: moving an unchanged diagnostic must not
    # make it appear new. Rule + repo-relative path + normalized message are stable.
    return (item["severity"], item["path"], item["rule"], item["message"])


def run_analyzer(app_root: Path) -> tuple[list[dict], dict]:
    command = ["dart", "analyze", "--format=machine"]
    completed = subprocess.run(command, cwd=app_root, capture_output=True, text=True)
    output = completed.stdout + (("\n" + completed.stderr) if completed.stderr else "")
    diagnostics = parse_machine_output(output, app_root)
    if completed.returncode not in (0, 1, 2) or (completed.returncode != 0 and not diagnostics):
        raise RuntimeError(
            f"Flutter analyzer execution failed in {app_root} (exit {completed.returncode})\n"
            + output[-12000:]
        )
    counts = {level: sum(item["severity"] == level for item in diagnostics)
              for level in ("ERROR", "WARNING", "INFO")}
    return diagnostics, {"command": command, "exit_code": completed.returncode,
                         "counts": counts, "total": len(diagnostics)}


def difference(base: list[dict], head: list[dict]) -> dict:
    base_counter = Counter(diagnostic_key(item) for item in base)
    head_counter = Counter(diagnostic_key(item) for item in head)
    base_by_key = {diagnostic_key(item): item for item in base}
    head_by_key = {diagnostic_key(item): item for item in head}
    added = []
    removed = []
    for key, count in (head_counter - base_counter).items():
        added.extend([head_by_key[key]] * count)
    for key, count in (base_counter - head_counter).items():
        removed.extend([base_by_key[key]] * count)
    return {
        "added": added,
        "removed": removed,
        "new_errors": [item for item in added if item["severity"] == "ERROR"],
        "new_warnings": [item for item in added if item["severity"] == "WARNING"],
        "new_infos": [item for item in added if item["severity"] == "INFO"],
    }


def write_json(path: Path, value: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base-app", required=True, type=Path)
    parser.add_argument("--head-app", required=True, type=Path)
    parser.add_argument("--output-dir", required=True, type=Path)
    args = parser.parse_args(argv)

    try:
        base, base_meta = run_analyzer(args.base_app)
        head, head_meta = run_analyzer(args.head_app)
    except (OSError, RuntimeError) as error:
        print(str(error), file=sys.stderr)
        return 2

    diff = difference(base, head)
    baseline = {
        "schema": 1,
        "normalization": "severity + repo-relative path + rule + whitespace-normalized message; line/column excluded",
        "source": "PR base checkout",
        "summary": base_meta,
        "diagnostics": base,
    }
    report = {
        "schema": 1,
        "base": base_meta,
        "head": head_meta,
        "added": diff["added"],
        "removed": diff["removed"],
        "new_errors": diff["new_errors"],
        "new_warnings": diff["new_warnings"],
        "new_infos": diff["new_infos"],
        "gate": "FAIL" if diff["new_errors"] or diff["new_warnings"] else "PASS",
    }
    write_json(args.output_dir / "flutter-analyze-baseline.json", baseline)
    write_json(args.output_dir / "flutter-analyze-diff.json", report)
    print("Base analyzer issues: " + json.dumps(base_meta["counts"], sort_keys=True))
    print("Head analyzer issues: " + json.dumps(head_meta["counts"], sort_keys=True))
    print("New diagnostics: errors={0}, warnings={1}, infos={2}".format(
        len(diff["new_errors"]), len(diff["new_warnings"]), len(diff["new_infos"])))
    print("Analyzer regression gate: " + report["gate"])
    return 1 if report["gate"] == "FAIL" else 0


if __name__ == "__main__":
    sys.exit(main())
