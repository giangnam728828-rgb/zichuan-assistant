"""Extra, unfiltered replay to save the two temporary negative-fixture TAP logs.
No replacement of test functions/cleanup, gate methods, executables or exit codes.
"""
from pathlib import Path
import sys, runpy, json, tempfile, hashlib

out = Path(sys.argv[1]).resolve()
out.mkdir(exist_ok=False)
script = 'tooling/ohos/tests/run-gates.test.py'
tmp = Path(tempfile.gettempdir()).resolve()

def save_logs(event, args):
    if event != 'shutil.rmtree' or not isinstance(args[0], (str,Path)):
        return
    root = Path(args[0])
    if not root.is_absolute() or root.parent.resolve() != tmp: return
    for name in ('skipped', 'git-client-marker'):
        group = root/'out/groups'/name
        result = group/'result.json'
        if not result.is_file(): continue
        to = out/name
        to.mkdir(exist_ok=False)
        # Child streams as stored by unmodified Gates.run.
        for file in ('result.json','stdout.log','stderr.log','command-start.json'):
            (to/file).write_bytes((group/file).read_bytes())
        if name=='git-client-marker':
            (to/'wrapped.tap').write_bytes((root/'out/git-client-marker/stdout.log').read_bytes())

sys.addaudithook(save_logs)
sys.argv = [script, '-v']
runpy.run_path(script,run_name='__main__')
