#!/usr/bin/env python3
"""Prefetch only byte-identical pinned runtime inputs into the repo CAS/cache.

Environment setup only: no recipe, lock, patch or product file is changed.
"""
import concurrent.futures
import json
import os
import pathlib
import shutil
import sys
from http.client import HTTPException
from urllib.error import HTTPError
import urllib.request

abi = sys.argv[1]
out_jsonl = sys.argv[2]
sys.path.insert(0, str(pathlib.Path('runtime/lib').resolve()))
import input_store as store  # noqa: E402

cache = pathlib.Path('runtime/.cache').resolve()
cas = cache / 'input-store'
values, _pins = store.shell_inputs(pathlib.Path.cwd())
objects = [
    o for o in store.inventory(pathlib.Path.cwd())
    if any(r.get('abi') in ('both', abi) or r.get('kind') in ('npm', 'node_guest_and_x64_build_host') for r in o['refs'])
]


def get(o):
    r = o['refs'][0]
    kind, name = r['kind'], r['name']
    urls = list(o['urls'])
    dest = None
    try:
        if kind == 'npm':
            urls.insert(0, urls[0].replace('https://registry.npmmirror.com/', 'https://registry.npmjs.org/'))
        elif kind == 'ubuntu_deb':
            if abi == 'arm64-v8a' or r.get('abi') == 'arm64-v8a':
                urls.insert(0, urls[0].replace(values['UBUNTU_ARCHIVE_ARM64'], 'https://ports.ubuntu.com/ubuntu-ports'))
            else:
                urls.insert(0, urls[0].replace('https://mirrors.tuna.tsinghua.edu.cn/ubuntu', 'https://archive.ubuntu.com/ubuntu'))
                urls.insert(1, urls[0].replace('https://mirrors.tuna.tsinghua.edu.cn/ubuntu', 'https://security.ubuntu.com/ubuntu'))
            dest = cache / 'ubuntu/debs' / name
        elif kind == 'termux_jni':
            urls.append(urls[0].replace('packages.termux.dev', 'termux.librehat.com'))
            dest = cache / 'termux' / name
        elif kind == 'ubuntu_base':
            urls.insert(0, 'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/' + name)
            dest = cache / 'ubuntu' / values['UBUNTU_VERSION'] / name
        elif kind.startswith('node'):
            urls.insert(0, 'https://nodejs.org/dist/v24.22.1/' + name)
            dest = cache / 'node/v24.22.1' / name
        elif kind == 'python':
            urls.reverse()
            dest = cache / 'python' / values['PBS_RELEASE'] / name
        elif kind == 'proot_source_for_COPYING':
            dest = cache / 'termux' / name
        else:
            return dict(kind=kind, name=name, skipped='unknown kind')
        tries = []
        for url in dict.fromkeys(urls):
            try:
                req = urllib.request.Request(store.checked_url(url), headers={'User-Agent': 'ZA-PR4B-verified-cache/1'})
                with urllib.request.urlopen(req, timeout=40) as resp:
                    if not resp.url.startswith('https://'):
                        raise ValueError('insecure redirect')
                    incoming = store.store_stream(resp, o, cas)
            except (OSError, HTTPException, store.TransportError) as ex:
                tries.append([url, type(ex).__name__, getattr(ex, 'code', None)])
                continue
            store.verify_file(incoming, o)
            if dest:
                dest.parent.mkdir(parents=True, exist_ok=True)
                if not dest.exists():
                    try:
                        os.link(incoming, dest)
                    except OSError:
                        shutil.copy2(incoming, dest)
            return dict(kind=kind, name=name, sha256=store.digest_file(incoming, 'sha256'), source=url, errors=tries)
        return dict(kind=kind, name=name, source=None, errors=tries)
    except Exception as ex:
        return dict(kind=kind, name=name, source=None, fatal=repr(ex))


results = []
with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool, open(out_jsonl, 'w') as out:
    for row in pool.map(get, objects):
        out.write(json.dumps(row) + '\n')
        out.flush()
        results.append(row)

npm = [r for r in results if r['kind'] == 'npm']
missing_npm = [r for r in npm if not r.get('source')]
print(json.dumps({
    'total': len(results),
    'npm_total': len(npm),
    'npm_missing': len(missing_npm),
    'non_npm_missing': sum(1 for r in results if r['kind'] != 'npm' and not r.get('source')),
}))
sys.exit(0 if npm and not missing_npm else 2)
