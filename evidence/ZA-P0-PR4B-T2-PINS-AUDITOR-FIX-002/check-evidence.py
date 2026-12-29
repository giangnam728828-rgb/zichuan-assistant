"""Cross-check the addendum against immutable records. No patching, extraction or XZ scan."""
import csv
import hashlib
import json
from pathlib import Path
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
READABLE = HERE.parent / 'ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001'
RESULTS = HERE.parent / 'ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001/results'
RAW = 'ZA-P0-PR4B-POSTFIX-RECOVERY-001-T2-PINS-RAW-EVIDENCE-SUPPLEMENT-001'
ZIP = HERE.parent / RAW / (RAW + '.zip')


def rows(path):
    with path.open(encoding='utf-8-sig', newline='') as f:
        return list(csv.DictReader(f))


def check_positions():
    report = RESULTS / 'transitions-220.jsonl'
    offsets = RESULTS / 'position-mismatches.csv'
    assert hashlib.sha256(report.read_bytes()).hexdigest() == '0eaedda4c6481ef0033e878563aa93f957bb797fb5324a9e47432de59e11d1ce'
    assert hashlib.sha256(offsets.read_bytes()).hexdigest() == '3eb0203e5be9641966b7b598ffcdd72dea1439a403049e590abb7da35bbcac5e'
    steps = [json.loads(line) for line in report.read_bytes().splitlines()]
    original = rows(READABLE / '04-build-and-transform/index/transitions-220.csv')
    assert len(steps) == len(original) == 220
    expected = []
    for step, old in zip(steps, original, strict=True):
        assert {key: str(step[key]) for key in old} == old
        assert step['result'] == 'BYTE_CHAIN_MATCH'
        failed = False
        for h in step['positions']:
            delta = h['actual_old'] - h['old_start']
            assert delta == h['actual_new'] - h['new_start']
            assert h['strict'] == ('POSITION_MISMATCH' if delta else 'MATCH')
            if delta:
                failed = True
                expected.append((h['id'], step['step'], step['id'], step['patch'], step['path'], delta))
        assert step['strict'] == ('FAIL' if failed else 'MATCH')
    actual = [(r['hunk'], int(r['step']), r['target'], r['patch'], r['path'], int(r['offset']))
              for r in rows(offsets)]
    assert sum(len(s['positions']) for s in steps) == 555
    assert actual == expected and len(actual) == 43
    hunks, transitions, targets, patches, paths, _ = zip(*actual, strict=True)
    assert len(set(hunks)) == 43
    assert len(set(transitions)) == len(set(patches)) == 19
    assert len(set(targets)) == len(set(paths)) == 9
    first = steps[84]['positions'][2]
    assert (first['id'], first['old_start'], first['new_start'], first['actual_old'],
            first['actual_new'], first['prior_delta']) == ('H194', 3106, 3119, 3111, 3124, 13)
    print('Records only: 220 steps, 555 hunks; 43 offsets / 19 patches / 19 steps / 9 paths. Strict FAIL.')


def check_correction(z):
    note = json.loads((HERE / 'u09-correction.json').read_bytes())
    assert note['task'] == HERE.name and note['baseline'] == 'fef76e6ce507ed0a6d1a8f7b36070d174a7b8cd8'
    assert (note['record'], note['target']) == ('U09', 'P041')
    for name in ('unavailable-evidence.csv', 'unavail-evidence.csv'):
        old, = (r for r in rows(READABLE / '05-verification' / name) if r['id'] == 'U09')
        assert old['subject'] == note['subject'] and old['status'] == note['previous_status'] == 'UNAVAILABLE'
    assert note['corrected_status'] == 'PARTIALLY_AVAILABLE / SUPPORT_COPY_PRESENT'
    assert note['full_rootfs_xz_in_raw_zip'] is False
    assert note['full_rootfs_xz_independently_verified_in_this_task'] is False
    assert note['original_bytes_generated_reconstructed_or_replaced'] is False
    p, = (r for r in json.loads(z.read('index/absent-7.json')) if r['id'] == 'P041')
    assert p['classification_from_previous'] == note['declaration_status_unchanged'] == 'EXPECTED_PRUNED'
    js = p['retained_entry_path']
    assert p['tar_path'] == js.removesuffix('.js') + '.d.ts' and p['archive_occurrences'] == 0
    direct = 'archive/members/' + js
    assert note['direct_export']['path'] == direct and note['direct_export']['present'] is False
    names = z.namelist()
    members = rows(READABLE / '00-original-archive/archive-members.csv')
    index = rows(READABLE / '01-index/evidence-index.csv')
    assert len(set(names)) == len(names) == len(members) == len(index) == 616
    assert set(names) == {m['archive_path'] for m in members} == {e['original_path'] for e in index}
    assert direct not in names and sum(n.startswith('archive/members/') for n in names) == 100
    paths = ['archive/support/' + js, 'assembly-support/' + js.removeprefix('opt/dsh/')]
    blobs = []
    for copy, path in zip(note['support_copies'], paths, strict=True):
        assert path == copy['path']
        i = copy['archive_members_csv_line'] - 2  # 1-based, including header
        assert 0 <= i < len(members)
        m, e = members[i], index[i]
        assert m['archive_path'] == e['original_path'] == path and e['member_id'] == copy['member_id']
        assert m['export_path'] == e['export_path'] == '02-pins-source-and-output/' + path
        blob = z.read(path)
        assert blob == (READABLE / m['export_path']).read_bytes()
        assert m['crc32'] == e['crc32'] == hex(z.getinfo(path).CRC)
        assert int(m['bytes']) == int(e['bytes']) == len(blob) == copy['bytes'] == 284
        digest = hashlib.sha256(blob).hexdigest()
        assert digest == m['original_sha256'] == e['original_sha256'] == copy['sha256'] == p['retained_entry_sha256']
        blobs.append(blob)
        print(e['member_id'], path, len(blob), digest)
    assert blobs[0] == blobs[1]
    assert json.loads(z.read('records/06-artifacts/initial-discrepancy.json'))['exit'] == 1
    assert json.loads(z.read('records/06-artifacts/identity.json'))['strict_all_pins'] == 'NOT_SATISFIED'
    print('U09: support only. No direct export or independent XZ recheck. Historical Pins exit 1 / NOT_SATISFIED.')


if __name__ == '__main__':
    if not __debug__:
        raise SystemExit('Assertions required; do not use -O or -OO.')
    check_positions()
    assert hashlib.sha256(ZIP.read_bytes()).hexdigest() == '68550207434a9fdc5ea7786d62e2b107531c52dfee21c1b43dd558a6d2754d53'
    with ZipFile(ZIP) as archive:
        check_correction(archive)
