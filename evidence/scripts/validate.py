"""Run unfiltered runner contracts. Output directory must be new."""
import datetime, json, os, subprocess, sys
from pathlib import Path

cwd = Path(sys.argv[1]).resolve()
out = Path(sys.argv[2]).resolve()
out.mkdir(parents=True,exist_ok=False)
options = {'PYTHONPYCACHEPREFIX':str(out.parent.parent.parent / 'pycache-fix001')}
now = lambda:datetime.datetime.now().astimezone().isoformat()
script = 'tooling/ohos/tests/run-gates.test.py'
def run(tag,argv):
    start = now()
    p = subprocess.run(argv,cwd=cwd,env={**os.environ, **options},capture_output=True)
    data = dict(start=start,end=now(),cwd=str(cwd),envOverride=options,argv=argv,exit=p.returncode,
                stdoutBytes=len(p.stdout),stderrBytes=len(p.stderr))
    (out/(tag+'.stdout')).write_bytes(p.stdout)
    (out/(tag+'.stderr')).write_bytes(p.stderr)
    (out/(tag+'.json')).write_text(json.dumps(data,indent=2)+'\n')
    print(tag,data,flush=True)
    if p.returncode: print((p.stdout+p.stderr).decode(errors='replace'),flush=True)
    return p
if run('01-py_compile',['python3','-m','py_compile','tooling/ohos/run-gates.py']).returncode: sys.exit(1)
suite = run('02-unittest-module',['python3','-m','unittest',script,'-v'])
if suite.returncode and b'ModuleNotFoundError' in suite.stderr and b'run-gates' in suite.stderr:
    suite = run('03-unittest-script',['python3',script,'-v'])
check = run('04-diff-check',['git','diff','--check'])
print('suite end:',suite.stderr.decode(errors='replace').splitlines()[-4:])
sys.exit(suite.returncode or check.returncode)
