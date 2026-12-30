#!/usr/bin/env python3
"""Native ARM64 evidence harness. Supply the fixed source, TAR, manifest and a new output directory.

Root only prepares/restores fixtures and observes processes. The CLI, probes and
all Profile children execute after GNU chroot drops credentials. Reuse the exact
PR4 variant and assess functions; keep the original capture I/O and deadlines.
"""
import argparse
import hashlib
import importlib.util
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
import traceback

UID = GID = 65534
EXPECTED = ("positive pair second restart missing dependency tools-missing invalid throw duplicate "
            "wrong-name wrong-version permission dir-permission syntax recovery metadata-missing "
            "metadata-escape metadata-read-error metadata-malformed metadata-nested entry-escape "
            "dispose-error overlap").split()
ORIGINAL = '3ef9ad4e83bb791fa59b8f1c056b244c8c4d58cae1adc28436565602d395f6eb'
TAR_SHA = '21e7e54157136e398c43495691246a8cb8a8c1e06944ec656378ad654811c9f3'
NODE = '/opt/node/bin/node'


def require(condition, note):
    if not condition:
        raise ValueError(note)


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def store(path, data):
    with path.open('x', encoding='utf8') as stream:
        json.dump(data, stream, ensure_ascii=False, indent=2)
        stream.write('\n')


def command(root, *args):
    return ['/usr/bin/setpriv', '--no-new-privs', '--bounding-set=-dac_override,-dac_read_search',
            '/usr/sbin/chroot', f'--userspec={UID}:{GID}', f'--groups={GID}', str(root),
            '/bin/sh', '-c', 'cd "$HOME" && exec "$@"', 'profile', *args]


def observe(child, wd, out):
    # Inspect the actual post-exec Node PID from the host, not sudo or a probe.
    # No /proc bind-mount inside the chroot. Capture errors rather than guessing.
    proc = Path('/proc') / str(child.pid)
    data = dict(pid=child.pid, verified=False)
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline and child.poll() is None:
        try:
            argv = (proc / 'cmdline').read_bytes().decode().rstrip('\0').split('\0')
            if argv[0] != NODE:
                time.sleep(0.002)
                continue
            status = dict(line.split(':', 1) for line in (proc / 'status').read_text().splitlines())
            keys = 'Uid Gid Groups CapInh CapPrm CapEff CapBnd CapAmb NoNewPrivs'.split()
            ids = {k: status[k].strip() for k in keys}
            data.update(argv=argv, status=ids, cwd=os.readlink(proc / 'cwd'), exe=os.readlink(proc / 'exe'),
                        session=os.getsid(child.pid), pgid=os.getpgid(child.pid))
            data['verified'] = (ids['Uid'].split() == [str(UID)] * 4 and ids['Gid'].split() == [str(GID)] * 4
                                and ids['Groups'].split() == [str(GID)] and ids['NoNewPrivs'] == '1'
                                and all(int(ids[k], 16) == 0 for k in ('CapInh', 'CapPrm', 'CapEff', 'CapAmb'))
                                and not int(ids['CapBnd'], 16) & 6 and (proc / 'cwd').samefile(wd)
                                and (proc / 'exe').samefile(wd.parents[1] / NODE.lstrip('/'))
                                and data['session'] == data['pgid'] == child.pid)
            break
        except OSError as exc:
            data['observationError'] = repr(exc)
            time.sleep(0.005)
    store(out / 'identity.json', data)
    return data


PROBE = r"""
const fs = require('node:fs');
const dirs = [process.env.HOME, process.env.DSH_HOME, process.env.TMPDIR].map(dir => {
  const {uid,gid,mode} = fs.statSync(dir);
  fs.accessSync(dir, fs.constants.W_OK | fs.constants.X_OK);
  return {dir,uid,gid,mode:mode & 511};
});
const proof = {dirs,uid:process.getuid(),gid:process.getgid(),cwd:process.cwd(),pid:process.pid};
const target = process.argv[1];
if (target) {
  proof.path = target;
  proof.mode = fs.statSync(target).mode & 511;
  for (const [key, op] of [['list', () => fs.readdirSync(target)],
                           ['entry', () => fs.readFileSync(target+'/index.js')]]) {
    try { op(); proof[key]='ACCESSIBLE'; } catch(e) { proof[key]=e.code; }
  }
}
console.log(JSON.stringify(proof));
"""


def residual(root):
    # Also catch processes which detached from the original process group.
    pids = []
    for path in Path('/proc').glob('[0-9]*/root'):
        try:
            if os.readlink(path) == str(root):
                pids.append(int(path.parent.name))
        except (FileNotFoundError, PermissionError, ProcessLookupError):
            continue
    return pids


def capture(base, root, mode, out):
    DRIVER, HERE, PATCH = base.DRIVER, base.HERE, base.PATCH
    guest = '/tmp/za-profile-' + mode
    wd = root / guest.lstrip('/')
    if wd.resolve() != wd or not wd.is_relative_to(root):
        raise ValueError(wd)
    wd.mkdir(mode=0o700)
    env = dict(HOME=guest, DSH_HOME=guest + '/home', TMPDIR=guest, LANG='C.UTF-8',
               PATH='/opt/node/bin:/usr/local/bin:/usr/bin:/bin', DSH_TELEMETRY_DISABLED='1', NO_COLOR='1')
    os.chown(wd, UID, GID)
    (wd / 'home').mkdir(mode=0o700)
    os.chown(wd / 'home', UID, GID)
    target = str(Path(base.ENTRY).parent) if mode == 'dir-permission' else ''
    probe = command(root, NODE, '-e', PROBE, target)
    checked = subprocess.run(probe, cwd=root.parent, env=env, capture_output=True, timeout=15)
    (out / 'probe.stdout').write_bytes(checked.stdout)
    (out / 'probe.stderr').write_bytes(checked.stderr)
    store(out / 'probe-command.json', dict(cmd=probe, exit=checked.returncode, env=env))
    checked.check_returncode()
    if mode in ('cli', 'dump'):
        args = ['/usr/local/bin/dsh', 'web', '--patch', PATCH]
        args += ['--dump-config'] if mode == 'dump' else ['--host', '127.0.0.1', '--port', '0', '--no-open']
    else:
        shutil.copyfile(DRIVER, wd / DRIVER.name)
        shutil.copyfile(HERE / 'profile-disposals.mjs', wd / 'profile-disposals.mjs')
        args = ['/opt/node/bin/node', '--unhandled-rejections=strict', '--trace-warnings', '--trace-exit',
                '--import=/opt/dsh-go/boot-cache.mjs', './' + DRIVER.name, 'web', mode, PATCH]
    cmd = command(root, *args)
    start = time.time()
    timed_out = False
    ready = False
    prefix = {'stdout': b'', 'stderr': b''}
    with subprocess.Popen(cmd, env=env, cwd=root.parent, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, start_new_session=True) as child:
        identity = observe(child, wd, out)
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
                  observer=None if mode in ('dump', 'cli') else digest(HERE / 'profile-disposals.mjs'),
                  reaped=not Path(f'/proc/{child.pid}').exists())
    if (wd / 'disposals.jsonl').is_file():
        shutil.copyfile(wd / 'disposals.jsonl', out / 'disposals.jsonl')
    result.update(identityVerified=identity['verified'], residual=residual(root))
    store(out / 'command.json', result)
    return result


def verify_case(d, result, row, base):
    mode = result['mode']
    info = json.loads((d / 'identity.json').read_bytes())
    probe = json.loads((d / 'probe.stdout').read_bytes())
    require(info['pid'] == result['pid'] and result['identityVerified'], 'Node kernel credentials')
    require(probe['uid'] == UID and probe['gid'] == GID and probe['cwd'] == result['env']['HOME']
            and all((x['uid'], x['gid'], x['mode']) == (UID, GID, 0o700) for x in probe['dirs']), 'directories')
    require(result['group_gone'] and result['reaped'] and not result['timeout'] and not result['residual'], 'processes')
    for label in ('stdout', 'stderr'):
        data = (d / label).read_bytes()
        require(digest(d / label) == result['streams'][label]['sha256'], 'stream digest')
        require(b'shutdown watchdog expired' not in data and b'forceExitOnce' not in data, 'watchdog')
    if mode in ('cli', 'dump'):
        require(result['exit'] == 0 and (result['cli_sigterm'] if mode == 'cli' else
                'name: file://' + base.ENTRY in (d / 'stdout').read_text()), 'product CLI')
        return
    require(not row['failed'] and row['checks'] and not row['early'], 'original PR4 checks')
    life = [json.loads(s) for s in (d / 'disposals.jsonl').read_bytes().splitlines()]
    ids = [[e['id'] for e in life if e['kind'] == key] for key in ('begin', 'end')]
    require(sorted(ids[0]) == sorted(ids[1]) and len(set(ids[0])) == len(ids[0]) == row['completed'] > 0,
            'disposer IDs must match one-to-one')
    if mode == 'dir-permission':
        mutation = json.loads((d / 'mutation.json').read_bytes())
        require(probe['mode'] == 0 and probe['path'] == mutation['permission_path'] == str(Path(base.ENTRY).parent)
                and mutation['permissions'] == '0o0' and probe['list'] == probe['entry'] == 'EACCES', 'kernel denial')
        trace = [json.loads(s[6:]) for s in (d / 'stdout').read_text().splitlines() if s.startswith('TRACE ')]
        rejected = [x for x in trace if x['type'] == 'boot.rejected']
        require(len(rejected) == 1 and rejected[0].get('code') == 'ERR_SUITE_IDENTITY'
                and not any(x['type'] in ('EntryTree.import', 'registry.plugin', 'apply', 'tool', 'section',
                                          'route', 'live') for x in trace), 'pre-import identity rejection')
        store(d / 'denial.json', dict(probe=probe, rejection=rejected, counts=row['counts'],
                                      audit=[x for x in trace if x['type'] == 'audit']))


def run(base, root, out):
    HERE, ENTRY, PATCH, inside = base.HERE, base.ENTRY, base.PATCH, base.inside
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
    rows = []
    for mode in ('dump', 'cli', *base.CASES):
        d = out / mode
        d.mkdir()
        summary = dict(name=mode, status='FAIL')
        rows.append(summary)
        try:
            with base.variant(root, mode, d):
                result = capture(base, root, mode, d)
            summary.update(exit=result['exit'], restored=True, pid=result['pid'])
            row = None
            if mode in base.CASES:
                row = base.assess(d, result, pins)
                matrix.append(row)
                summary.update(checks=len(row['checks']), failed=row['failed'], begun=row['disposers'],
                               completed=row['completed'])
            verify_case(d, result, row, base)
            summary['status'] = 'PASS'
        except Exception:
            (d / 'failure.txt').write_text(traceback.format_exc())
            traceback.print_exc()
        print(json.dumps(summary), flush=True)
    store(out / 'matrix.json', matrix)
    passed = sum(row['status'] == 'PASS' for row in rows[2:])
    remaining = residual(root)
    ok = (passed == 24 and [a['case'] for a in matrix] == EXPECTED and not remaining
          and all(r['status'] == 'PASS' for r in rows))
    store(out / 'result.json', dict(T1_ARM64_RUNTIME_PROFILE='PASS' if ok else 'FAIL', controls=rows[:2],
          cases=rows[2:], passed=passed, skipped=24-len(matrix), residual=remaining))
    return int(not ok)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('source', 'tar', 'manifest', 'out'):
        parser.add_argument(key, type=Path)
    args = parser.parse_args()
    require(os.getuid() == os.geteuid() == 0 and os.uname().machine == 'aarch64', 'native ARM64 root preparer')
    os.umask(0o022)
    original = args.source.resolve() / 'runtime/tests/run-suite-profile.py'
    require(digest(original) == ORIGINAL, 'driver hash')
    spec = importlib.util.spec_from_file_location('pinned_pr4', original)
    base = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(base)
    require(list(base.CASES) == EXPECTED and len(set(EXPECTED)) == 24, 'case coverage')
    meta = json.loads(args.manifest.read_bytes())
    require(meta['tarSha256'] == digest(args.tar) == TAR_SHA and meta['nodeVersion'] == '24.22.1'
            and meta['dshVersion'] == '0.2.2-rc.1', 'not the original Runtime')
    args.out.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix='za-suite-') as temp:
        root = Path(temp).resolve()
        with tarfile.open(args.tar, 'r:') as archive:
            archive.extractall(root, filter='data')
        # mkdtemp is 0700. Grant traversal of this root, not ownership of the product.
        root.chmod(0o755)
        return run(base, root, args.out.resolve())


if __name__ == '__main__':
    raise SystemExit(main())
