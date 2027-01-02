#!/usr/bin/env python3
"""Fetch a bounded Kotlin/JUnit CLI only, not Gradle or an Android SDK.

All jars must match the Maven Central HTTPS sidecar and (after bootstrap)
the SHA-256 lock. Existing jars are verified, never replaced.
"""
from pathlib import Path
import hashlib, json, re, sys, urllib.request, zipfile

ROOT = Path(__file__).resolve().parent
LIB = ROOT / 'tool-jars'
LOCK = ROOT / 'jars.lock.json'
BASE = 'https://repo.maven.apache.org/maven2/'
MAX_BYTES = 85_000_000
K = 'org.jetbrains.kotlin'
V = '2.4.0'
PACKAGES = [
    (K, 'kotlin-compiler-embeddable', V), (K, 'kotlin-build-tools-api', V),
    (K, 'kotlin-stdlib', V), (K, 'kotlin-script-runtime', V),
    (K, 'kotlin-reflect', '1.6.10'), (K, 'kotlin-daemon-embeddable', V),
    ('org.jetbrains.kotlinx', 'kotlinx-coroutines-core-jvm', '1.8.0'),
    ('org.jetbrains', 'annotations', '13.0'), ('junit', 'junit', '4.13.2'),
    ('org.hamcrest', 'hamcrest-core', '1.3'),
]


def get(url, method='GET'):
    response = urllib.request.urlopen(urllib.request.Request(url, method=method), timeout=45)
    if response.status != 200 or response.geturl() != url:
        raise RuntimeError('Unexpected HTTP source/status: ' + url)
    return response


def digest(file, alg):
    with file.open('rb') as src:
        return hashlib.file_digest(src, alg).hexdigest()


def main():
    if sys.argv[1:] not in (['--plan'], ['--fetch']):
        sys.exit('Use --plan (metadata only) or --fetch (temporary, <=85 MB).')
    pinned = json.loads(LOCK.read_text()) if LOCK.is_file() else {}
    plan = {}
    total = 0
    for group, package, ver in PACKAGES:
        name = f'{package}-{ver}.jar'
        url = f"{BASE}{group.replace('.', '/')}/{package}/{ver}/{name}"
        with get(url, 'HEAD') as r:
            size = int(r.headers['Content-Length'])
        with get(url + '.sha1') as r:
            checksum = r.read(128).decode('ascii').strip().split()[0].lower()
        if not re.fullmatch('[a-f0-9]{40}', checksum) or size <= 0:
            raise ValueError('Invalid metadata for ' + name)
        plan[name] = {'url': url, 'bytes': size, 'sha1': checksum}
        if pinned and any(pinned[name][key] != value for key, value in plan[name].items()):
            raise ValueError('Metadata drift: ' + name)
        print('Maven Central', name, size, 'bytes; sha1', checksum, flush=True)
        total += size
    print('Planned bytes:', total, 'hard cap:', MAX_BYTES, flush=True)
    if total > MAX_BYTES:
        raise ValueError('Too much data, stopping before jar download')
    if sys.argv[1:] == ['--plan']:
        return
    LIB.mkdir(exist_ok=True)
    if LIB.resolve() != LIB:
        raise ValueError('The compiler directory must not be symlinked')
    for name, meta in plan.items():
        file = LIB / name
        if file.is_symlink():
            raise ValueError('Unexpected symlink: ' + name)
        size = meta['bytes']
        if not file.exists():
            with get(meta['url']) as r, file.open('xb') as out:
                if int(r.headers['Content-Length']) != size:
                    raise ValueError('Invalid response length: ' + name)
                left = size
                while left:
                    data = r.read(min(1024 * 1024, left))
                    if not data:
                        raise ValueError('Short download: ' + name)
                    out.write(data)
                    left -= len(data)
        if file.stat().st_size != size or digest(file, 'sha1') != meta['sha1']:
            raise ValueError('Published checksum mismatch: ' + name)
        meta['sha256'] = digest(file, 'sha256')
        if pinned and meta != pinned[name]:
            raise ValueError('Pinned SHA-256 mismatch: ' + name)
        with zipfile.ZipFile(file) as archive:
            if archive.testzip() is not None:
                raise ValueError('Damaged jar: ' + name)
        print('Verified bytes + sidecar + jar CRC:', file.name, 'sha256', meta['sha256'], flush=True)
    if not pinned:
        with LOCK.open('x') as out:
            json.dump(plan, out, indent=2)
            out.write('\n')
    elif plan != pinned:
        raise ValueError('Jar set mismatch')
    print('All verified:', len(plan), 'jars,', total, 'bytes; no SDK, no Gradle.')


if __name__ == '__main__':
    main()
