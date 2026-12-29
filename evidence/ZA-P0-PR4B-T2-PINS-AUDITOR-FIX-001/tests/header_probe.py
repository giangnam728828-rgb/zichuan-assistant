"""Probe the unmodified legacy parser/loop with a header-only change in memory.
The archive/manifest and runtime are never changed. This is a layer test, not
an assertion that a modified archive would pass its outer integrity checks.
"""
import hashlib
from pathlib import Path
import runpy
import sys
import zipfile

BASE = Path(__file__).resolve().parents[2]
OLD = BASE / 'ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001/04-build-and-transform/verify-raw.py'
TASK = 'ZA-P0-PR4B-POSTFIX-RECOVERY-001-T2-PINS-RAW-EVIDENCE-SUPPLEMENT-001'
RAW = BASE / TASK / (TASK + '.zip')
FIXED = Path(__file__).resolve().parents[1] / '04-build-and-transform/verify-raw.py'


def main():
    assert __debug__
    assert hashlib.sha256(OLD.read_bytes()).hexdigest() == 'a62897ef478125dbbcfccdc52be8d05a29d25c209414ecf03305d4dad5f91dcb'
    with zipfile.ZipFile(RAW) as z:
        assert z.read('verify-raw.py') == OLD.read_bytes()
        patch = z.read('runtime/patches/cordis-effect-dispose-completion.diff')
        path = 'node_modules/@deepseek-ai/cordis/lib/index.js'
        source = z.read('original/' + path)
    sys.argv = [str(OLD), str(RAW)]
    baseline = runpy.run_path(str(OLD))
    baseline['Z'].close()
    fixed = runpy.run_path(str(FIXED))
    expected = baseline['steps'][0]['after_pin']
    original = b'@@ -470,12 +470,26 @@'
    assert patch.count(original) == 1
    print('H001 step=1; in-memory layer only; archive/patch files not written')
    for old, new in [(470, 470), (471, 470), (470, 471), (471, 471)]:
        header = f'@@ -{old},12 +{new},26 @@'.encode()
        changed = patch.replace(original, header, 1)
        assert patch.splitlines(keepends=True)[3:] == changed.splitlines(keepends=True)[3:]
        [(name, chunks)] = baseline['diff_parts'](changed)
        assert name == path
        observed = source
        # Exact legacy loop, verify-raw.py:159-160; no patch SHA gate in this layer.
        for left, right in chunks:
            assert left and observed.count(left) == 1
            observed = observed.replace(left, right, 1)
        assert hashlib.sha256(observed).hexdigest() == expected
        [(name, hunks)] = fixed['diff_parts'](changed)
        assert name == path
        try:
            actual = fixed['apply_strict'](source, hunks, expected)
        except fixed['PositionError'] as e:
            assert header != original
            verdict = 'REJECT: ' + str(e)
        else:
            assert header == original and actual == observed
            verdict = 'ACCEPT'
        print(f'{header.decode()} body=same legacy=ACCEPT after={expected} strict={verdict}')


if __name__ == '__main__':
    main()
