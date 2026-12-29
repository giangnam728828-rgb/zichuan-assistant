"""Run individual fixtures as child processes; a rejection must really exit 1."""
import hashlib
from pathlib import Path
import runpy
import subprocess
import sys

HERE = Path(__file__).resolve()
SCRIPT = HERE.parents[1] / '04-build-and-transform/verify-raw.py'
A = b'--- a/node_modules/a\n+++ b/node_modules/a\n'
B = b'--- a/node_modules/b\t2026\n+++ b/node_modules/b\t2026\n'
SINGLE = b'@@ -2 +2 @@ section\n-b\n+B\n'
SOURCE, OUTPUT = b'a\nb\nc\n', b'a\nB\nc\n'
FIRST = b'@@ -1 +1 @@\n-a\n+A\n'
LAST = b'@@ -3 +3 @@\n-c\n+C\n'
GROW = b'@@ -1 +1,2 @@\n-a\n+A\n+AA\n'
SHRINK = b'@@ -2,2 +3 @@\n b\n-c\n'
MARK = b'\\ No newline at end of file\n'
EOF = b'@@ -1 +1 @@\n-a\n' + MARK + b'+A\n' + MARK

# (diff, source/expected bytes in file order, expected rejection text or None)
# Negative fixtures do not update the expected output pin to match the mutation.
CASES = {}


def case(name, body, fail=None, src=SOURCE, dst=OUTPUT):
    CASES[name] = A + body, {'node_modules/a': (src, dst)}, fail


case('normal', SINGLE)
case('old_start_only', SINGLE.replace(b'-2', b'-1'), 'new boundary')
case('new_start_only', SINGLE.replace(b'+2', b'+1'), 'new boundary')
case('both_starts_only', SINGLE.replace(b'2', b'1'), 'old lines do not match')
case('source_changed', SINGLE, 'old lines do not match', src=b'a\nX\nc\n')
case('context_changed', b'@@ -1,2 +1,2 @@\n x\n-b\n+B\n', 'old lines do not match')
case('wrong_deletion', SINGLE.replace(b'-b', b'-z'), 'old lines do not match')
case('wrong_addition', SINGLE.replace(b'+B', b'+X'), 'after pin mismatch')
case('reversed', LAST + FIRST, 'reversed, overlapping', dst=b'A\nb\nC\n')
case('overlap', b'@@ -1,2 +1,2 @@\n-a\n+A\n b\n' + SINGLE, 'overlapping')
case('second_hunk_unmatched', FIRST + LAST.replace(b'-c', b'-d'), 'old lines do not match')
case('adjacent_grow_shrink', GROW + SHRINK, dst=b'A\nAA\nb\n')
case('later_delta_wrong', GROW + SHRINK.replace(b'+3', b'+2'), 'new boundary')
case('gap_and_delta', GROW + LAST.replace(b'+3', b'+4'), dst=b'A\nAA\nb\nC\n')
case('before_first', b'@@ -0,0 +1 @@\n+X\n', dst=b'X\n'+SOURCE)
case('at_eof', b'@@ -3,0 +4 @@\n+x\n', dst=SOURCE+b'x\n')
case('empty_input', b'@@ -0,0 +1 @@\n+X\n', src=b'', dst=b'X\n')
case('empty_output', b'@@ -1,3 +0,0 @@\n-a\n-b\n-c\n', dst=b'')
case('delete_then_insert', b'@@ -2 +1,0 @@\n-b\n@@ -2,0 +2 @@\n+B\n')
case('insertion_past_eof', b'@@ -4,0 +5 @@\n+x\n', 'out of bounds')
case('zero_nonempty_start', b'@@ -0 +1 @@\n-a\n+A\n', 'invalid range')
case('invalid_count', b'@@ -1,1 +1,2 @@\n-a\n+A\n', 'truncated hunk')
case('body_overflow', SINGLE + b'+unexpected\n', 'expected file headers')
case('extra_old_line', b'@@ -1 +1 @@\n-a\n-b\n+A\n', 'count or EOF marker')
case('header_missing_sign', b'@@ 2 +2 @@\n-b\n+B\n', 'bad hunk header')
case('premature_end', b'@@ -2 +2 @@\n-b\n+B', 'missing diff LF')
case('unterminated_both', EOF, src=b'a', dst=b'A')
case('unterminated_new', FIRST + MARK, src=b'a\n', dst=b'A')
case('unterminated_old', b'@@ -1 +1 @@\n-a\n' + MARK + b'+A\n', src=b'a', dst=b'A\n')
case('unterminated_context', b'@@ -1,2 +1,2 @@\n-a\n+A\n b\n' + MARK, src=b'a\nb', dst=b'A\nb')
case('false_old_eof', EOF, 'old lines do not match', src=b'a\n', dst=b'A')
case('false_new_eof', FIRST + MARK, 'before EOF', dst=b'Ab\nc\n')
case('marker_in_middle', b'@@ -1,2 +1,2 @@\n a\n'+MARK+b'-b\n+B\n', 'count or EOF marker')
case('stray_marker', SINGLE + MARK + MARK, 'expected file headers')
case('crlf_payload', SINGLE.replace(b'\n', b'\r\n'), src=SOURCE.replace(b'\n', b'\r\n'), dst=OUTPUT.replace(b'\n', b'\r\n'))
case('crlf_not_lf', SINGLE, 'old lines do not match', src=b'a\nb\r\nc\n')
case('bare_blank_context', b'@@ -1,2 +1,2 @@\n\n-b\n+B\n', src=b'\nb\n', dst=b'\nB\n')
case('unicode_separator_not_lf', SINGLE, src=b'a\xe2\x80\xa8x\nb\n', dst=b'a\xe2\x80\xa8x\nB\n')
case('header_like_content', b'@@ -1 +1 @@\n--- x\n+++ y\n', src=b'-- x\n', dst=b'++ y\n')
case('substring_not_a_line', SINGLE, 'old lines do not match', src=b'a\nxb\nc\n')
case('repeated_text_at_exact_line', SINGLE, src=b'b\nb\n', dst=b'b\nB\n')
case('repeated_text_wrong_pin', SINGLE.replace(b'2', b'1'), 'after pin mismatch', src=b'b\nb\n', dst=b'b\nB\n')
CASES['multiple_files'] = A + GROW + B + SINGLE, {
    'node_modules/a': (SOURCE, b'A\nAA\nb\nc\n'), 'node_modules/b': (SOURCE, OUTPUT)}, None
CASES['mismatched_paths'] = A.replace(b'b/node_modules/a', b'b/node_modules/b') + SINGLE, {}, 'inconsistent'
CASES['relative_escape'] = A.replace(b'/a\n', b'/../a\n') + SINGLE, {}, 'invalid patch path'
CASES['repeated_path'] = (A + SINGLE)*2, {}, 'repeated file'
CASES['no_file'] = SINGLE, {}, 'expected file headers'
CASES['dangling_file'] = A + SINGLE + B, {}, 'no hunks'
CASES['git_paths'] = b'diff --git a/node_modules/b b/node_modules/b\n' + A + SINGLE, {}, 'inconsistent'


def run_one(name):
    api = runpy.run_path(str(SCRIPT))
    diff, files, _ = CASES[name]
    try:
        blocks = api['diff_parts'](diff)
        assert [n for n, _ in blocks] == list(files)
        for path, hunks in blocks:
            src, dst = files[path]
            assert api['apply_strict'](src, hunks, hashlib.sha256(dst).hexdigest()) == dst
    except ValueError as e:
        sys.exit(f'REJECT: {e}')
    print('ACCEPT')


def suite():
    failed = 0
    for name, (_, _, reason) in CASES.items():
        proc = subprocess.run([sys.executable, '-IB', str(HERE), name], text=True, capture_output=True)
        ok = ((proc.returncode == 1 and not proc.stdout and proc.stderr.startswith('REJECT: ')
               and reason in proc.stderr) if reason else
              (proc.returncode == 0 and proc.stdout == 'ACCEPT\n' and not proc.stderr))
        print(f'{name} expected_exit={int(bool(reason))} exit={proc.returncode} {"ok" if ok else "ERROR"}')
        sys.stdout.write(proc.stdout + proc.stderr)
        failed += not ok
    print(f'cases={len(CASES)} expected_rejections={sum(bool(t[2]) for t in CASES.values())} failures={failed}')
    return int(bool(failed))


if __name__ == '__main__':
    if not __debug__:
        sys.exit('Do not use -O')
    if len(sys.argv) == 2:
        run_one(sys.argv[1])
    else:
        sys.exit(suite())
