#!/usr/bin/env python3
"""Opt-in test for a trusted, locally built, native-architecture Runtime.

Run with Python 3.12 and chroot, NOT against a live DSH installation:
  python3 runtime/tests/run-suite-profile.py ROOTFS.tar MANIFEST.json NEW_EVIDENCE_DIR
Use the uncompressed monolithic tar and its ABI manifest. No npm install or
external search path is used. All mutations are in a fresh temporary root.
"""
import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import selectors
import shutil
import signal
import subprocess
import tarfile
import tempfile
import time

HERE = Path(__file__).resolve().parent
ENTRY = '/opt/dsh/node_modules/zichuan-suite/lib/index.js'
PATCH = '/etc/dsh-app/dsh-web.patch.yml'
DRIVER = HERE / 'suite-profile.mjs'
CHROOT = '/usr/sbin/chroot'
CASES = ('positive', 'second', 'restart', 'missing', 'dependency', 'invalid', 'throw', 'duplicate',
         'wrong-name', 'wrong-version', 'permission', 'syntax', 'recovery')
TOOLS = ['zichuan_build', 'zichuan_deliver']
ROUTES = ['/zichuan/api/status', '/zichuan/api/build', '/zichuan/api/ping']
SECTIONS = ['zichuan-workflow']


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def store(path, data):
    with path.open('x', encoding='utf8') as stream:
        json.dump(data, stream, ensure_ascii=False, indent=2)
        stream.write('\n')


def inside(root, path):
    p = root / path.lstrip('/')
    if p.resolve() != p or not p.is_relative_to(root) or not p.is_file():
        raise ValueError(f'not an isolated regular file: {path}')
    return p


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f'expected unique fixture anchor: {old}')
    return text.replace(old, new)


@contextmanager
def variant(root, mode, out):
    entry = inside(root, ENTRY)
    target = entry
    if mode == 'invalid':
        target = inside(root, PATCH)
    elif mode == 'dependency':
        target = inside(root, str(Path(ENTRY).with_name('security.js')))
    elif mode in ('wrong-name', 'wrong-version'):
        target = inside(root, str(Path(ENTRY).parents[1] / 'package.json'))
    old = target.read_text()
    original = digest(target)
    permissions = target.stat().st_mode & 0o777
    new = old
    if mode == 'invalid':
        new = replace_once(old, 'name: ' + ENTRY, 'name: /opt/dsh/node_modules/zichuan-suite/lib/')
    elif mode == 'throw':
        new = replace_once(old, '  /* ---------------------------------------------------------------- 工具 2 */', '''
  ctx.effect(() => {
    const fn = () => {}
    process.on('za:partial', fn)
    const timer = setInterval(fn, 60000)
    return () => {
      clearInterval(timer)
      process.off('za:partial', fn)
      console.log('PARTIAL_DISPOSED')
    }
  }, 'partial activation sentinel')
  console.log('PARTIAL_STARTED')
  throw new Error('ZA deliberate init failure')''')
    elif mode == 'duplicate':
        new = replace_once(old, "name: 'zichuan_deliver'", "name: 'zichuan_build'")
    elif mode in ('wrong-name', 'wrong-version'):
        key = mode.split('-')[1]
        bad = 'foreign-suite' if key == 'name' else '9.9.9'
        new = replace_once(old, f'"{key}": "{json.loads(old)[key]}"', f'"{key}": "{bad}"')
    elif mode == 'syntax':
        new = old + '\nexport const = ;\n'
    hidden = target.with_name(target.name + '.absent')
    if hidden.exists() or hidden.is_symlink():
        raise FileExistsError(hidden)
    try:
        if mode in ('missing', 'dependency'):
            target.rename(hidden)
        elif mode == 'permission':
            target.chmod(0)
        elif new != old:
            target.write_text(new)
            (out / ('fixture-' + target.name)).write_text(new)
        store(out / 'mutation.json', dict(mode=mode, path='/' + str(target.relative_to(root)),
              before=original, during=None if not target.exists() else hashlib.sha256(new.encode()).hexdigest(),
              permissions=oct(target.stat().st_mode & 0o777) if target.exists() else None))
        yield
    finally:
        if hidden.exists():
            if target.exists() or hidden.resolve() != hidden or not hidden.is_relative_to(root):
                raise ValueError('unexpected fixture replacement')
            hidden.rename(target)
        elif mode == 'permission':
            target.chmod(permissions)
        elif new != old:
            target.write_text(old)
        if digest(target) != original or target.stat().st_mode & 0o777 != permissions:
            raise ValueError('fixture restoration failed')


def capture(root, mode, out):
    guest = '/tmp/za-profile-' + mode
    wd = root / guest.lstrip('/')
    if wd.resolve() != wd or not wd.is_relative_to(root):
        raise ValueError(wd)
    wd.mkdir(mode=0o700)
    env = dict(HOME=guest, DSH_HOME=guest + '/home', TMPDIR=guest, LANG='C.UTF-8',
               PATH='/opt/node/bin:/usr/local/bin:/usr/bin:/bin', DSH_TELEMETRY_DISABLED='1', NO_COLOR='1')
    if mode in ('cli', 'dump'):
        args = ['/usr/local/bin/dsh', 'web', '--patch', PATCH]
        args += ['--dump-config'] if mode == 'dump' else ['--host', '127.0.0.1', '--port', '0', '--no-open']
    else:
        shutil.copyfile(DRIVER, wd / DRIVER.name)
        args = ['/opt/node/bin/node', '--unhandled-rejections=strict', '--trace-warnings', '--trace-exit',
                '--import=/opt/dsh-go/boot-cache.mjs', './' + DRIVER.name, 'web', mode, PATCH]
    cmd = [CHROOT, str(root), '/bin/sh', '-c', 'cd "$HOME" && exec "$@"', 'profile', *args]
    start = time.time()
    timed_out = False
    ready = False
    prefix = {'stdout': b'', 'stderr': b''}
    with subprocess.Popen(cmd, env=env, cwd=root.parent, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, start_new_session=True) as child:
        try:
            if mode == 'cli':
                deadline = time.monotonic() + 60
                with selectors.DefaultSelector() as selector:
                    selector.register(child.stdout, selectors.EVENT_READ, 'stdout')
                    selector.register(child.stderr, selectors.EVENT_READ, 'stderr')
                    while selector.get_map() and not ready and time.monotonic() < deadline:
                        for key, _ in selector.select(max(0, deadline - time.monotonic())):
                            chunk = os.read(key.fd, 65536)
                            if not chunk:
                                selector.unregister(key.fd)
                                continue
                            prefix[key.data] += chunk
                            if b'dsh web: http://127.0.0.1:' in prefix[key.data]:
                                ready = True
                    if ready:
                        child.terminate()
            stdout, stderr = child.communicate(timeout=90 if mode != 'cli' else 10)
        except subprocess.TimeoutExpired:
            timed_out = True
            os.killpg(child.pid, signal.SIGKILL)
            stdout, stderr = child.communicate()
    stdout = prefix['stdout'] + stdout
    stderr = prefix['stderr'] + stderr
    streams = {}
    for label, data in [('stdout', stdout), ('stderr', stderr)]:
        safe, count = re.subn(rb'([?&](?:token|auth_token|access_token|code)=)[^\s"\'&\x1b]+', rb'\1[REDACTED]', data)
        (out / label).write_bytes(safe)
        streams[label] = dict(redactions=count, raw_sha256=hashlib.sha256(data).hexdigest(), sha256=digest(out / label))
    profile = wd / 'home/profiles/web'
    for name in ('package.json', 'cordis.yml', 'cordis.patch.yml'):
        if (profile / name).is_file():
            shutil.copyfile(profile / name, out / name)
    result = dict(mode=mode, cmd=cmd, cwd=str(root.parent), env=env, pid=child.pid,
                  exit=child.returncode, timeout=timed_out, start=start, end=time.time(), streams=streams,
                  driver=None if mode in ('dump', 'cli') else digest(DRIVER), cli_sigterm=ready,
                  reaped=not Path(f'/proc/{child.pid}').exists())
    store(out / 'command.json', result)
    return result
