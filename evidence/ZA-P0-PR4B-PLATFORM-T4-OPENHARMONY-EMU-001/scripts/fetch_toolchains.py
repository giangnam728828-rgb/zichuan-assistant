#!/usr/bin/env python3
"""Extract only the Linux toolchains inner zip from the OpenHarmony SDK tarball."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import tarfile
import zipfile

p = argparse.ArgumentParser()
p.add_argument('--tar', required=True)
p.add_argument('--out', required=True)
args = p.parse_args()

out = Path(args.out).resolve()
out.mkdir(parents=True, exist_ok=True)
found = None
with tarfile.open(args.tar, 'r|*') as tf:
    for m in tf:
        parts = Path(m.name).parts
        base = Path(m.name).name
        if 'linux' in parts and 'windows' not in parts and m.isfile() and base.endswith('.zip') and 'toolchains' in base.lower():
            found = m.name
            dest = out / base
            h = hashlib.sha256()
            with tf.extractfile(m) as src, open(dest, 'wb') as dst:
                while True:
                    b = src.read(1024 * 1024)
                    if not b:
                        break
                    dst.write(b)
                    h.update(b)
            inner_info = dict(member=m.name, file=str(dest), bytes=dest.stat().st_size, sha256=h.hexdigest())
            break

if not found:
    raise SystemExit('Linux toolchains zip not found inside SDK tarball')

inner_zip = Path(inner_info['file'])
unpacked = out / 'unpacked'
unpacked.mkdir(exist_ok=True)
with zipfile.ZipFile(inner_zip) as z:
    (out / 'inner-zip-listing.txt').write_text('\n'.join(z.namelist()) + '\n')
    z.extractall(unpacked)

# zipfile does not restore Unix mode bits; restore executable bit on ELF files and scripts.
for f in unpacked.rglob('*'):
    if f.is_file() and not f.is_symlink():
        try:
            with open(f, 'rb') as fh:
                magic = fh.read(4)
            if magic == b'\x7fELF':
                f.chmod(f.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        except OSError:
            pass

hdcs = [str(f) for f in unpacked.rglob('hdc') if f.is_file()]
manifests = [str(f) for f in unpacked.rglob('oh-uni-package.json') if f.is_file()]
result = dict(inner=inner_info, hdcs=hdcs, manifests=manifests, unpacked=str(unpacked))
(out / 'extract-result.json').write_text(json.dumps(result, indent=2) + '\n')
print(json.dumps(result, indent=2))
