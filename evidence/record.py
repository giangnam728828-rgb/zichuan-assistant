#!/usr/bin/python3
"""Run from the private task directory. Preserve separate raw streams; no credentials or env dump."""
import sys, os, json, shlex, subprocess, datetime, platform, pathlib, locale, shutil, hashlib
P=pathlib.Path
root=P(__file__).resolve().parent
raw=root/'out'/'raw'
key, place, *cmd=sys.argv[1:]
wd=(root/place).resolve()
folder=raw/key
folder.mkdir(parents=True, exist_ok=False)
env=os.environ.copy()
env.update(GIT_TERMINAL_PROMPT='0', GIT_LFS_SKIP_SMUDGE='1',TZ='Asia/Taipei', LC_ALL='C.UTF-8')
def now(): return datetime.datetime.now(datetime.timezone.utc).astimezone().isoformat()
meta={'start':now(),'cwd':str(wd),'argv':cmd,'command':shlex.join(cmd),'program':shutil.which(cmd[0]),'platform':platform.platform(),'python':sys.version,'os':platform.freedesktop_os_release().get('PRETTY_NAME'),'selected_env':{k:env.get(k) for k in ('GIT_TERMINAL_PROMPT','GIT_LFS_SKIP_SMUDGE','TZ','LANG','LC_ALL','PYTHONUTF8','PYTHONDONTWRITEBYTECODE')},'wrapper_sha256':hashlib.sha256(P(__file__).read_bytes()).hexdigest()}
print(key, meta['command'],flush=True)
(folder/'command.json').write_text(json.dumps(meta,ensure_ascii=False,indent=2)+'\n')
with (folder/'stdout').open('xb') as out, (folder/'stderr').open('xb') as err:
    status=subprocess.run(cmd,cwd=wd,env=env,stdin=subprocess.DEVNULL,stdout=out,stderr=err).returncode
meta.update(end=now(),exit_code=status)
for stream in ('stdout','stderr'):
    b=(folder/stream).read_bytes()
    meta[stream]={'bytes':len(b),'sha256':hashlib.sha256(b).hexdigest()}
    if len(b)<4300: print(b.decode(errors='replace'),end='',file=getattr(sys,stream))
    else: print(f'{stream}: {len(b)} bytes saved')
(folder/'result.json').write_text(json.dumps(meta,ensure_ascii=False,indent=2)+'\n')
(folder/'exit-code').write_text(f'{status}\n')
print(key, 'exit',status,flush=True)
sys.exit(status if status>=0 else 128-status)
