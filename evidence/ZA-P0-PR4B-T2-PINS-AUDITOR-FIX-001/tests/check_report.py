"""Re-read the diagnostic JSONL against the unchanged readable evidence.

Coding-AI consistency test, not acceptance. No verifier import or text search:
rebuild each result by splicing measured byte ranges from right to left.
Print every differing coordinate as CSV. Exit zero means the report is
faithful, NOT that the patch headers all match.
"""
import csv
import hashlib
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parents[1]
BASE = HERE.parent / 'ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001'
BUILD = BASE / '04-build-and-transform'
PINS = BASE / '02-pins-source-and-output'


def digest(data):
    return hashlib.sha256(data).hexdigest()


def records(path):
    with path.open(encoding='utf-8-sig', newline='') as f:
        return list(csv.DictReader(f))


def check(report):
    trace = [json.loads(line) for line in report.read_bytes().splitlines()]
    steps = records(BUILD / 'index/transitions-220.csv')
    corpus = records(BUILD / 'hunks-555.csv')
    assert len(trace) == len(steps) == 220 and len(corpus) == 555
    states = defaultdict(list)
    seen = 0
    failed, mismatches = set(), []
    for row, edge in zip(trace, steps, strict=True):
        positions = row.pop('positions')
        verdict = row.pop('strict')
        assert {k: str(v) for k, v in row.items()} == edge
        assert len(positions) == row['hunks']
        step, p = row['step'], row['path']
        if not states[p]:
            states[p].append(('npm', (PINS / 'original' / p).read_bytes()))
        source = states[p][-1][1]
        assert digest(source) == row['before_pin'] == row['before_recomputed']
        patch = (BUILD / 'runtime/patches' / row['patch']).read_bytes()
        assert digest(patch) == row['patch_sha256']
        lines = patch.splitlines(keepends=True)
        spans = []
        consumed = delta = 0
        for j, pos in enumerate(positions, 1):
            meta = corpus[seen]
            seen += 1
            assert meta['hunk_id'] == pos['id'] == f'H{seen:03}'
            assert int(meta['transition']) == step and int(meta['hunk_no']) == j
            assert meta['target_id'] == row['id'] and meta['path'] == p
            assert meta['patch'] == row['patch'] and meta['patch_sha256'] == row['patch_sha256']
            line = int(meta['diff_header_line'])
            assert pos['diff_line'] == line
            header = lines[line-1].split(b'@@')[1].split()
            for side, token in zip(('old', 'new'), header, strict=True):
                start, _, count = token[1:].partition(b',')
                assert pos[side+'_start'] == int(start)
                assert pos[side+'_count'] == int(count or 1) == int(meta[side+'_lines'])
            body = lines[line:int(meta['diff_end_line'])]
            assert all(s[0:1] in (b' ', b'-', b'+') and s.endswith(b'\n') for s in body)
            old = b''.join(s[1:] for s in body if not s.startswith(b'+'))
            new = b''.join(s[1:] for s in body if not s.startswith(b'-'))
            for side, data in [('old', old), ('new', new)]:
                assert digest(data) == meta[side+'_sha256'] == pos[side+'_sha256']
                assert len(data) == int(meta[side+'_bytes'])
                assert data.count(b'\n') == pos[side+'_count']
            a, b = pos['old_byte'], pos['new_byte']
            assert a >= consumed and (not a or source[a-1] == 10)
            assert source[a:a+len(old)] == old
            assert source.count(b'\n', 0, a) + 1 == pos['actual_old']
            assert pos['prior_delta'] == delta == pos['actual_new'] - pos['actual_old']
            delta += pos['new_count'] - pos['old_count']
            spans.append((a, old, b, new, pos['actual_new']))
            consumed = a + len(old)
            offset = pos['actual_old'] - pos['old_start']
            assert offset == pos['actual_new'] - pos['new_start']
            assert pos['strict'] == ('POSITION_MISMATCH' if offset else 'MATCH')
            if offset:
                failed.add(step)
                # Earlier content at the given line is not evidence of authorship.
                start = pos['old_start'] - 1
                hits = [str(k) for k, buf in states[p][:-1]
                        if b''.join(buf.splitlines(keepends=True)[start:start+pos['old_count']]) == old]
                mismatches.append([pos['id'], step, row['id'], row['patch'], p, line,
                                   pos['old_start'], pos['actual_old'], pos['new_start'],
                                   pos['actual_new'], pos['prior_delta'], offset, ';'.join(hits)])
        assert verdict == ('FAIL' if step in failed else 'MATCH')
        out = source
        for a, old, b, new, actual in reversed(spans):
            out = out[:a] + new + out[a+len(old):]
        assert digest(out) == row['after_pin'] == row['after_recomputed']
        for a, old, b, new, actual in spans:
            assert b >= 0 and (not b or out[b-1] == 10) and out[b:b+len(new)] == new
            assert out.count(b'\n', 0, b) + 1 == actual
        states[p].append((step, out))
    assert seen == 555 and len(states) == 107
    assert all((PINS / 'assembled' / p).read_bytes() == chain[-1][1] for p, chain in states.items())
    writer = csv.writer(sys.stdout, lineterminator='\n')
    writer.writerow('hunk step target patch path diff_line old_start actual_old new_start actual_new prior_delta offset earlier_same_content_at_declared_old_line'.split())
    writer.writerows(mismatches)
    print('Byte-offset report check: 220 edges, 555 ordered spans and block hashes, 107 assembled outputs agree.', file=sys.stderr)
    print(f'Strict disagreements: {len(mismatches)} hunks, {len(failed)} steps, '
          f'{len(set(r[3] for r in mismatches))} patches, {len(set(r[2] for r in mismatches))} targets; '
          f'earlier state with same text at old_start: {sum(bool(r[-1]) for r in mismatches)}.', file=sys.stderr)


if __name__ == '__main__':
    if not __debug__:
        sys.exit('Do not use -O')
    check(Path(sys.argv[1]) if len(sys.argv) > 1 else HERE / 'results/transitions-220.jsonl')
