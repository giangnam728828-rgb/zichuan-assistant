"""Read-only structural counterexample. Exit 2=missing direct edges; 0=no missing witness; 1=bad evidence.
Usage: python3 -B scripts/repro.py before|fixed [actual checkout]; defaults to bundled source evidence.
No imports of repository code. Does not read B's old plans or execute any gate.
"""
import ast, hashlib, json, sys
from pathlib import Path
if not __debug__: raise RuntimeError('Do not use -O')
root = Path(__file__).resolve().parents[1]
view = sys.argv[1]
assert view in ('before','fixed')
repo = Path(sys.argv[2]).resolve() if len(sys.argv)>2 else None
R = 'tooling/ohos/run-gates.py'
T = 'tooling/ohos/tests/run-gates.test.py'
JS = 'runtime/tests/ohos/plugin-generation-boundaries.test.mjs'
W = 'runtime/tests/ohos/current-android-targets.py'
P = 'android-targets'
H = 'ohos-test-helpers'
TARGET = '<OUT>/targets/ohos-prefix'
sha = lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
plan = root / 'plans' / (view+'.json')
data = json.loads(plan.read_text())
assert data['commit']=='5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22'
print('view',view,'plan SHA256',sha(plan),'starting commit',data['commit'])
text={}
for path in [R,T,JS,W]:
    bundled = root/'patch'/(view if path in (R,T) else 'shared')/path
    source = repo/path if repo else bundled
    assert sha(source)==sha(bundled),path
    if path in (R,T): assert sha(source)==data['sha256'][path],path
    text[path]=source.read_text(); print(path,sha(source))
def check(path,number,fragment):
    s=text[path].splitlines()[number-1]
    assert fragment in s,(path,number,s)
    print(f'{path}:{number}',s.strip())
for hit in [(R,629,"'--out', o / 'targets'"),(W,145,"out / (label + '-prefix')"),
            (W,147,'shutil.copytree(source, prefix'),(W,181,"clone('ohos', pristine)"),
            (W,183,"run('ohos', candidate, prefix, 'ohos')"),(R,503,"o / 'targets/ohos-prefix'"),
            (R,1298,"'DSH_PREFIX': str(prefix())"),(R,449,'value.update(extra()'),
            (R,640,"needs=('android-targets',)"),(R,1358,"for mode in ['strict', 'plain']"),
            (R,1359,"'plugin-generation-boundaries-' + mode"),(R,1360,'extra=plugin_contract_env'),
            (JS,7,"join(process.env.DSH_PREFIX, 'node_modules/@deepseek-ai/dsh-app-boot/lib/index.js')"),
            (JS,35,"join(process.env.DSH_PREFIX, 'node_modules/@deepseek-ai/dsh/package.json')")]: check(*hit)
assert text[JS].splitlines()[6].startswith('const { loadProfile, createRuntimeResolution } = await import(')
rows={r['label']:r for r in data['rows']}
assert len(rows)==len(data['rows'])==460 and P in rows[H]['needs']
assert rows[P]['argv'][-2:]==['--out','<OUT>/targets']
node,=[n for n in ast.walk(ast.parse(text[R])) if isinstance(n,ast.Call) and n.lineno==1359 and isinstance(n.func,ast.Attribute) and n.func.attr=='node_tests']
needs=ast.literal_eval(next(k.value for k in node.keywords if k.arg=='needs'))
constants={n.targets[0].id: set(ast.literal_eval(n.value)) for n in ast.parse(text[T]).body if isinstance(n,ast.Assign) and isinstance(n.targets[0],ast.Name) and n.targets[0].id.startswith('STAGE2_')}
expected={'rg-inputs'} | constants['STAGE2_ORIGINAL_EDGE_GROUPS'] | constants['STAGE2_PREFIX_CONSUMER_GROUPS'] | constants['STAGE2_ARTIFACT_CONSUMER_GROUPS'] | constants.get('STAGE2_EXTRA_PREFIX_READERS',set())
actual={name for name,r in rows.items() if P in r['needs']}
print('actual',len(actual),'declared',len(expected),'xor',sorted(actual^expected))
assert actual==expected
violations=[]
for mode in ['strict','plain']:
    label='plugin-generation-boundaries-'+mode
    r=rows[label]
    assert r['site']==node.lineno and r['mode']==mode and r['explicitTests']==[JS]
    assert r['call']==ast.get_source_segment(text[R],node)
    assert r['argv'][-1]=='<SRC>/'+JS and ('--jitless' in r['argv'])==(mode=='strict')
    assert r['env']['DSH_PREFIX']==r['extra']['DSH_PREFIX']==TARGET and 'DSH_PREFIX' not in r['common']
    assert r['helper']=='plugin_contract_env' and H in r['needs'] and 'prepared-inputs' in r['needs']
    assert list(needs)==r['needs']
    print(label,'argv',r['argv'],'extra.DSH_PREFIX',r['extra']['DSH_PREFIX'],'needs',r['needs'])
    print('direct:',label in actual,'via ohos-test-helpers:',P in rows[H]['needs'],'in declared union:',label in expected)
    if P not in r['needs']: violations.append(label)
print('STRUCTURAL_CONTRACT_VIOLATION' if violations else 'NO_MISSING_WITNESS', violations)
sys.exit(2 if violations else 0)
