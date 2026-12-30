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
CASES = ('positive', 'pair', 'second', 'restart', 'missing', 'dependency', 'tools-missing', 'invalid', 'throw', 'duplicate',
         'wrong-name', 'wrong-version', 'permission', 'dir-permission', 'syntax', 'recovery')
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
    elif mode == 'tools-missing':
        target = inside(root, '/opt/dsh/node_modules/@deepseek-ai/dsh-tools/lib/index.js')
    elif mode == 'dependency':
        target = inside(root, str(Path(ENTRY).with_name('security.js')))
    elif mode in ('wrong-name', 'wrong-version'):
        target = inside(root, str(Path(ENTRY).parents[1] / 'package.json'))
    old = target.read_text()
    original = digest(target)
    permission_target = target.parent if mode == 'dir-permission' else target
    permissions = permission_target.stat().st_mode & 0o777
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
        if mode in ('missing', 'dependency', 'tools-missing'):
            target.rename(hidden)
        elif mode in ('permission', 'dir-permission'):
            permission_target.chmod(0)
        elif new != old:
            target.write_text(new)
            (out / ('fixture-' + target.name)).write_text(new)
        store(out / 'mutation.json', dict(mode=mode, path='/' + str(target.relative_to(root)),
              before=original, during=None if mode in ('missing', 'dependency', 'tools-missing') else hashlib.sha256(new.encode()).hexdigest(),
              permission_path='/' + str(permission_target.relative_to(root)),
              permissions=oct(permission_target.stat().st_mode & 0o777) if permission_target.exists() else None))
        yield
    finally:
        if mode in ('permission', 'dir-permission'):
            permission_target.chmod(permissions)
        elif hidden.exists():
            if target.exists() or hidden.resolve() != hidden or not hidden.is_relative_to(root):
                raise ValueError('unexpected fixture replacement')
            hidden.rename(target)
        elif new != old:
            target.write_text(old)
        if digest(target) != original or permission_target.stat().st_mode & 0o777 != permissions:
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
        shutil.copyfile(HERE/'profile-disposals.mjs',wd/'profile-disposals.mjs')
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
    for name in ('package.json', 'cordis.yml', 'cordis.patch.yml', 'pnpm-workspace.yaml'):
        if (profile / name).is_file():
            shutil.copyfile(profile / name, out / name)
    try:
        os.killpg(child.pid, 0)
        group_gone = False
    except ProcessLookupError:
        group_gone = True
    result = dict(group_gone=group_gone, mode=mode, cmd=cmd, cwd=str(root.parent), env=env, pid=child.pid,
                  exit=child.returncode, timeout=timed_out, start=start, end=time.time(), streams=streams,
                  driver=None if mode in ('dump', 'cli') else digest(DRIVER), cli_sigterm=ready,
                  reaped=not Path(f'/proc/{child.pid}').exists())
    store(out / 'command.json', result)
    if (wd/'disposals.jsonl').exists():shutil.copyfile(wd/'disposals.jsonl',out/'disposals.jsonl')
    return result


def assess(out, result, pins):
    mode = result['mode']
    text = (out / 'stdout').read_text()
    stderr = (out / 'stderr').read_text()
    trace = [json.loads(line[6:]) for line in text.splitlines() if line.startswith('TRACE ')]
    failures = []
    checks = []

    def check(valid, label):
        checks.append(label)
        if not valid:
            failures.append(label)

    def rows(kind):
        return [x for x in trace if x['type'] == kind]

    def empty(x):
        return all(x.get(k) == [] for k in ('tools', 'sections', 'routes')) and x.get('probe') == 0

    def active(x):
        return (x.get('state') == 2 and x['listening'] and x['tools'] == TOOLS and
                x['routes'] == ROUTES and x['sections'] == SECTIONS)

    good = mode in ('positive', 'pair', 'second', 'restart', 'recovery')
    cycles = 2 if mode in ('positive', 'pair') else 1
    expected = 'activate once per boot, dispose completely' if good else 'reject before registration'
    if mode in ('throw', 'duplicate'):
        expected = 'reject activation, roll back partial registrations'
    check(result['reaped'] and result['group_gone'] and not result['timeout'], 'child and process group gone')
    check(not rows('earlyExit') and 'forceExitOnce' not in stderr, 'no forced exit')
    errors = [x for x in trace if x['type'] in ('import.error', 'fiber.error', 'fiber.rejected', 'boot.rejected')]
    live = rows('live')
    if good:
        check(len(live) == cycles and all(active(x) and x['targetCount'] == 1 for x in live), 'active inventory')
        check(all(x['name'] == 'zichuan-suite' and x['version'] == '1.0.0' for x in rows('start')), 'package identity')
        check(len(rows('boot.Loader')) == cycles and len(rows('ProfileRuntimeResolution')) == cycles, 'real profile loader')
        check(len(rows('EntryTree.import')) == cycles and all(x['name'] == 'file://' + ENTRY and
              x['base'].endswith('/home/profiles/web/') for x in rows('EntryTree.import')), 'entry and profile base')
        check(any(x.get('url') == 'file://' + ENTRY and x['parent'].endswith('/home/profiles/web/')
                  for x in rows('resolver')), 'actual entry resolution')
        for name, version in pins.items():
            deps = [d for x in live for d in x['dependencies'] if d['request'] == name]
            check(bool(deps) and all(d.get('name') == name and d.get('version') == version and
                  d['path'].startswith('/opt/dsh/node_modules/' + name + '/') for d in deps), name)
        check(len(rows('registry.plugin')) == cycles and all(x['namespace'] == 'zichuan-suite'
              for x in rows('registry.plugin')), 'registry identity/count')
        times = cycles + int(mode == 'restart')
        check(len(rows('apply')) == times and all(x['id'] == 'zichuan-suite' and x['tools'] and
              'tools' in x['inject'] for x in rows('apply')), 'context and apply count')
        order = [x['name'] for x in trace if x['type'] in ('tool', 'section', 'route')]
        check(order == (TOOLS + SECTIONS + ROUTES) * times, 'registration order and count')
        if mode in ('positive', 'restart'):
            check(len(rows('repeat')) == cycles and all(x['sameFiber'] and x['targets'] == 1 and active(x)
                  for x in rows('repeat')), 'repeat load idempotent')
        if mode == 'restart':
            check(len(rows('restart')) == 1 and active(rows('restart')[0]), 'real fiber restart')
        check(not errors, 'no activation error')
    elif mode in ('throw', 'duplicate'):
        needle = 'ZA deliberate init failure' if mode == 'throw' else 'already registered'
        check(any(needle in e['message'] for e in rows('fiber.rejected')), 'fiber propagates original failure')
        check(len(rows('apply')) == 1 and len(rows('tool')) == (1 if mode == 'throw' else 2), 'partial activation exercised')
        if mode == 'throw':
            check(text.count('PARTIAL_STARTED') == text.count('PARTIAL_DISPOSED') == 1, 'sentinel disposed once')
    else:
        check(not any(rows(k) for k in ('registry.plugin', 'apply', 'tool', 'section', 'route')), 'no registration attempt')
        check(bool(rows('start')) and bool(rows('boot.Loader')), 'failure reached real boot')
        check(bool(errors), 'explicit failure')
        if mode == 'tools-missing':
            check('dsh-tools' in stderr and 'watch (file:' not in stderr, 'missing shared module diagnosed by DSH')
    if not good:
        check(all(empty(x) and x.get('state') != 2 for x in live), 'no half-active plugin')
    if good or live:
        check(len(rows('shutdown.concurrent')) == cycles and all(x['same'] for x in rows('shutdown.concurrent')),
              'shutdown calls coalesced')
        check(result['exit'] == 0 and len(rows('beforeExit')) == 1, 'natural process exit')
        check(len(rows('closed')) == cycles and all(x['same'] and empty(x) and not x['listening']
              for x in rows('closed')), 'repeated shutdown and registration cleanup')
    else:
        check(result['exit'] != 0 and not rows('apply'), 'rejected before activation')
    baseline = next(iter(rows('start')), None)
    deltas = []
    if baseline:
        for end in rows('closed') + rows('beforeExit') + rows('earlyExit'):
            diff = {k: end['listeners'].get(k, 0) - baseline['listeners'].get(k, 0)
                    for k in sorted(end['listeners'].keys() | baseline['listeners'].keys())}
            deltas.append({k: v for k, v in diff.items() if v})
        check(not any(deltas), 'no process listener delta')
        for end in rows('beforeExit'):
            check(end['resources'] == baseline['resources'] and end['handles'] == baseline['handles']
                  and not end['requests'], 'handles and requests back to baseline')
    summary = dict(case=mode, expected=expected, exit=result['exit'], errors=errors, checks=checks,
                   failed=failures, listener_delta=deltas, beforeExit=len(rows('beforeExit')),
                   counts={k: len(rows(k)) for k in ('registry.plugin', 'apply', 'tool', 'route', 'section', 'closed')},
                   live=[{k: x.get(k) for k in ('state', 'tools', 'routes', 'sections', 'listening', 'probe')} for x in live],
                   early=rows('earlyExit'), reaped=result['reaped'], group_gone=result['group_gone'])
    store(out / 'assessment.json', summary)
    return summary


def run(root, out):
    lock = json.loads((HERE.parent / 'locks/dsh-0.2.2-rc.1/package-lock.json').read_text())
    pins = {name: lock['packages']['node_modules/' + name]['version']
            for name in ('@deepseek-ai/schemastery', '@deepseek-ai/dsh-tools')}
    entry = inside(root, ENTRY)
    patch = inside(root, PATCH)
    if (digest(entry) != digest(HERE.parents[1] / 'dsh-suite/lib/index.js') or
            patch.read_text().count('    - id: zichuan-suite\n      name: ' + ENTRY + '\n') != 1):
        raise ValueError('unexpected entry or overlay')
    shutil.copyfile(patch, out / 'dsh-web.patch.yml')
    matrix = []
    for mode in ('dump', 'cli', *CASES):
        d = out / mode
        d.mkdir()
        with variant(root, mode, d):
            result = capture(root, mode, d)
        if mode in ('dump', 'cli'):
            if (result['exit'] or result['timeout'] or not result['group_gone'] or
                    (mode == 'cli' and not result['cli_sigterm']) or
                    (mode == 'dump' and 'name: file://' + ENTRY not in (d / 'stdout').read_text())):
                raise RuntimeError(f'product CLI failure, see {d}')
            continue
        row = assess(d, result, pins)
        matrix.append(row)
        print(mode, row['exit'], row['counts'], row['failed'], flush=True)
        if mode in ('positive', 'pair', 'second', 'restart', 'recovery') and not (row['live'] and row['live'][0]['state'] == 2):
            raise RuntimeError('absolute entry did not activate: stop, inspect positive logs')
    store(out / 'matrix.json', matrix)
    return int(any(row['failed'] for row in matrix))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('tar', 'manifest', 'out'):
        parser.add_argument(key, type=Path)
    args = parser.parse_args()
    meta = json.loads(args.manifest.read_text())
    if (meta['tarSha256'] != digest(args.tar) or meta['nodeVersion'] != '24.22.1' or
            meta['dshVersion'] != '0.2.2-rc.1'):
        raise ValueError('unexpected archive or runtime version')
    args.out.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix='suite-profile-') as temp:
        root = Path(temp).resolve()
        with tarfile.open(args.tar, 'r:') as archive:
            archive.extractall(root, filter='data')
        return run(root, args.out.resolve())


if __name__ == '__main__':
    raise SystemExit(main())
