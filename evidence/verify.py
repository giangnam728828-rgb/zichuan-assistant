#!/usr/bin/env python3
"""Independent before/after registration audit. Run with python3 -I -B from the PR worktree, argument: evidence directory. No contract-test imports or external gate execution."""
import ast, collections, hashlib, json, sys, graphlib
from pathlib import Path
assert __debug__
out=Path(sys.argv[1]).resolve()
runner=Path('tooling/ohos/run-gates.py').resolve()
tests=runner.parent/'tests/run-gates.test.py'
old=(out/'raw/26-original-runner/stdout').read_bytes()
oldtest=(out/'raw/27-original-tests/stdout').read_bytes()
new=runner.read_bytes(); newtest=tests.read_bytes()
for buf,sha in zip((old,oldtest,new,newtest),('9cdecbd11a317526d555ec6d6a128a760ece0f42d00de0aa084c65df66e3d6e3','e41cccd3d2680e4e1079d9141e6cf5791c89935f62243e22e7d206ec7f28dbb4','dd3e78db3372582cc3244e8e54f05cf755d929b063059cbf44564e35e91a1320','5ae5a96d165f526ac99c590bfcd97efa439c0b42a6b5757d07662bd7555a27fd'),strict=True):
    assert hashlib.sha256(buf).hexdigest()==sha
contract='plugin_contract_env'; hmr='plugin_hmr_env'; prod='android-targets'
# Literal roster specified by the task, NOT derived from the patch/test.
roster={contract:'''plugin-package-lifecycle plugin-registry-fallback plugin-market-capabilities-native plugin-profile-recovery plugin-write-failure plugin-generation-boundaries-plain plugin-generation-boundaries-strict'''.split(),
        hmr:'''plugin-installer-sim plugin-installer-strict plugin-linkless-resolution-sim plugin-linkless-resolution-strict plugin-linkless-worker plugin-internal-workers plugin-effect-dispose plugin-hmr-update plugin-generation-reinstall plugin-locale-bom plugin-hmr-write-failure plugin-hmr-remove-failure plugin-hmr-restart'''.split()}
expected={name:helper for helper,names in roster.items() for name in names}
assert len(expected)==20 and list(map(len,roster.values()))==[7,13]
def lists(buf):
    return {s.targets[0].id:ast.literal_eval(s.value) for s in ast.parse(buf).body if isinstance(s,ast.Assign) and isinstance(s.targets[0],ast.Name) and s.targets[0].id.startswith('STAGE2_')}
orig,cur=lists(oldtest),lists(newtest)
assert sorted(cur.pop('STAGE2_EXTRA_PREFIX_READERS'))==sorted(expected)
assert cur==orig
keep=orig['STAGE2_PREFIX_CONSUMER_GROUPS']; non=orig['STAGE2_NON_CONSUMER_GROUPS']
assert (len(keep),len(non),len(set(keep+non)))==(34,99,133)
assert set(keep+non).isdisjoint(expected)
pre_edges=set(keep+orig['STAGE2_ORIGINAL_EDGE_GROUPS']+orig['STAGE2_ARTIFACT_CONSUMER_GROUPS']+['rg-inputs'])
def save(name,value):
    with (out/name).open('x') as fp: json.dump(value,fp,indent=2,ensure_ascii=False);fp.write('\n')

def capture(source,tag):
    ns={'__name__':'audit_'+tag,'__file__':str(runner)}
    exec(compile(source,str(runner),'exec'),ns)
    G=ns['Gates']; rows=[]
    class Audit(G):
        # Keep the real node_tests -> run handoff, intercept only sinks; no catch-and-ignore.
        def __init__(self,args):
            self.args=args;self.out=args.out;self.source=self.out/'source';self.flutter_source=self.out/'flutter-source'
            self.config={};self.paths={};self.base_env={};self.flutter_env={};self.original={};self.results={};self.rows=[];self.plan=[];self.covered=set()
            self.coverage=json.loads((runner.parent/'gate-coverage.json').read_text())
        def path(self,name,suffix=None):return self.out/'inputs'/name/(suffix or '')
        def internal(self,name,action,*,needs=(),**kw):
            rows.append(dict(label=name,kind='internal',needs=list(needs),line=sys._getframe(1).f_lineno))
        def run(self,name,argv,*,needs=(),tests=(),**kw):
            caller=sys._getframe(1)
            row=dict(label=name,kind='run',needs=list(needs),line=caller.f_lineno,tests=list(map(str,tests or ())))
            if caller.f_code is G.node_tests.__code__:
                x=caller.f_locals; f=x['extra']; helper=getattr(f,'__name__',None)
                row.update(kind='node_tests',line=caller.f_back.f_lineno,mode=x['mode'],helper=helper)
                assert list(x['needs'])==row['needs']
                if helper in roster:
                    prefix=f()['DSH_PREFIX']; assert prefix==str(self.out/'targets/ohos-prefix'),(name,prefix)
                    row['prefix']=str(Path(prefix).relative_to(self.out))
            rows.append(row)
        def finish(self):return rows
    ns['Gates']=Audit
    args=sys.argv
    try:
        sys.argv=[str(runner),'--config',str(runner.parent/'gate-inputs.example.json'),'--out',str(out/'registration-only')]
        assert ns['main']() is rows
    finally:sys.argv=args
    labels=[r['label'] for r in rows]; table={r['label']:r for r in rows}
    duplicates={k:v for k,v in collections.Counter(labels).items() if v!=1}
    assert not duplicates and len(labels)==len(table)==460,(duplicates,len(rows))
    graph={n:r['needs'] for n,r in table.items()}
    edges={(n,d) for n,deps in graph.items() for d in deps}
    missing={d for n,d in edges if d not in table}; selfdeps={n for n,d in edges if n==d}
    assert not missing and not selfdeps,(missing,selfdeps)
    order=list(graphlib.TopologicalSorter(graph).static_order()); assert len(order)==460
    assert all(order.index(d)<order.index(n) for n,d in edges)
    assert {r['label']:r['helper'] for r in rows if 'prefix' in r}==expected
    direct={n for n,d in edges if d==prod}
    assert direct==pre_edges.union(expected if tag=='after' else [])
    assert direct.isdisjoint(non)
    info=dict(labels=len(labels),unique=len(table),duplicates=duplicates,missing=sorted(missing),self_dependencies=sorted(selfdeps),cycles=0,topological_count=len(order),unique_edges=len(edges),android_targets_direct=len(direct),kinds=dict(collections.Counter(r['kind'] for r in rows)))
    save('graph-'+tag+'.json',dict(summary=info,registrations=rows,topological_order=order))
    print(tag,json.dumps(info));return table,edges,info
A,E,a=capture(old,'before');B,F,b=capture(new,'after')
assert list(A)==list(B)
assert F-E=={(n,prod) for n in expected} and not E-F
for n,r in A.items():
    assert B[n]==dict(r,needs=r['needs']+([prod] if n in expected else [])),n
for stem,modes in [('plugin-generation-boundaries',['plain','strict']),('plugin-installer',['sim','strict']),('plugin-linkless-resolution',['sim','strict'])]:
    found=[(n,r['mode']) for n,r in B.items() if f'runtime/tests/ohos/{stem}.test.mjs' in r.get('tests',[])]
    assert sorted(found)==sorted((stem+'-'+mode,mode) for mode in modes)
report=['# 20 个直接依赖逐项核验','', '比较原 HEAD 与候选的实际注册序列；保留原顺序，之前均无 `android-targets`，之后均只在末尾追加一次。`DSH_PREFIX` 全部为 `<out>/targets/ohos-prefix`。行号为注册调用起始行。','', '| # | 消费者 | 环境 | 模式 | 行 | 原 needs（按序、全部保留） | 新增 |','|---:|---|---|---|---:|---|---|']
for i,(n,h) in enumerate(expected.items(),1):
    row=B[n];assert row['prefix']=='targets/ohos-prefix' and row['helper']==h
    assert 'ohos-test-helpers' in row['needs'] and row['needs'].count(prod)==1
    assert ('native-loader' in row['needs'])==(h==hmr)
    report.append(f"| {i} | `{n}` | `{h}` | {row['mode']} | {row['line']} | {', '.join(A[n]['needs'])} | `android-targets` ✓ |")
    print(n,h,row['mode'],row['prefix'],'+android-targets OK')
with (out/'readers.md').open('x') as fp:fp.write('\n'.join(report)+'\n')
save('graph-summary.json',dict(before=a,after=b,added=sorted(F-E),removed=sorted(E-F),original_133_unchanged=True,non_consumers_unchanged=len(non),other_registrations_unchanged=460-len(expected),exact_ordered_needs=True))
print('PASS: exact edge delta +20/-0; original ordered needs retained; all 440 other registrations unchanged; original 34+99 unchanged; all three dynamic families verified.')
