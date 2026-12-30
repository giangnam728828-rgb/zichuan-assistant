"""Observe all three checkouts; recompute DAG, consumer sets and change envelope.
Run from evidence directory: python3 -B scripts/graph.py ../base ../before ../fixed
"""
import ast, collections, csv, graphlib, json, sys, subprocess
from pathlib import Path
from capture import capture, sha, RUNNER, TEST, COVERAGE, TARGET, PRODUCER
if not __debug__: raise RuntimeError('Do not use -O')
root = Path(__file__).resolve().parents[1]
out = root / 'plans'
repos = dict(zip(('base','before','fixed'),map(lambda p:Path(p).resolve(),sys.argv[1:]),strict=True))
base = 'f567728ac489115953ed7f110d2c3c39caaea68f'
head = '5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22'

def save(name,data): (out/name).write_text(json.dumps(data,indent=2,ensure_ascii=False)+'\n')
def table(name,header,values):
    with (out/name).open('w',newline='') as f:
        w=csv.writer(f);w.writerow(header);w.writerows(values)
def git(repo,*args): return subprocess.check_output(['git',*args],cwd=repo).decode().strip()
def declarations(repo):
    tree=ast.parse((repo/TEST).read_text())
    return {a.targets[0].id:ast.literal_eval(a.value) for a in tree.body if isinstance(a,ast.Assign)
            and isinstance(a.targets[0],ast.Name) and a.targets[0].id.startswith('STAGE2_')}
def unit(repo):
    tree=ast.parse((repo/TEST).read_text()); tests={}
    for cls in (c for c in tree.body if isinstance(c,ast.ClassDef)):
        for method in cls.body:
            if isinstance(method,ast.FunctionDef) and method.name.startswith('test_'):
                key=cls.name+'.'+method.name
                assert key not in tests
                tests[key]=collections.Counter(ast.unparse(n) for n in ast.walk(method) if isinstance(n,ast.Call)
                    and isinstance(n.func,ast.Attribute) and n.func.attr.startswith('assert'))
    return tests

def observe(key,repo):
    plan=capture(repo)
    plan['commit']=git(repo,'rev-parse','HEAD'); plan['commitTree']=git(repo,'rev-parse','HEAD^{tree}')
    plan['workingChanges']=git(repo,'diff','--name-only','HEAD').splitlines()
    assert plan['commit']==(base if key=='base' else head)
    assert plan['commitTree']==('61890f8a25789af7945d33fb63429a642f7f6590' if key=='base' else '4eb8e88d7d0506f349211f6cd85cf21d2383322d')
    assert plan['workingChanges']==([RUNNER,TEST] if key=='fixed' else [])
    assert not git(repo,'diff','--cached','--name-only')
    assert not git(repo,'ls-files','--others','--exclude-standard')
    save(key+'.json',plan)
    rows=plan['rows']; labels=[r['label'] for r in rows]; ix={v:i for i,v in enumerate(labels)}
    raw=[(r['label'],p) for r in rows for p in r['needs']]; edges=set(raw)
    mapping={r['label']:r['needs'] for r in rows}
    def dup(items): return sorted(k for k,n in collections.Counter(items).items() if n>1)
    targets={k for k,p in edges if p==PRODUCER}
    table(key+'-edges.csv',['consumer','producer'],sorted(edges))
    save(key+'-direct.json',sorted(targets))
    topo=[];cycle=[]
    try: topo=list(graphlib.TopologicalSorter(mapping).static_order())
    except graphlib.CycleError as e: cycle=e.args[1]
    save(key+'-topological.json',topo)
    defects=dict(duplicateLabels=dup(labels),duplicateEdges=dup(raw),missing=sorted((k,p) for k,p in edges if p not in ix),
                 selfEdges=sorted(k for k,p in edges if k==p),cycle=cycle,
                 nonPrior=sorted((k,p) for k,p in edges if ix.get(p,len(rows))>=ix[k]))
    s=dict(commit=plan['commit'],workingChanges=plan['workingChanges'],formal=sum(r['kind']!='internal' for r in rows),
           internal=sum(r['kind']=='internal' for r in rows),total=len(rows),unique=len(ix),rawEdges=len(raw),
           edges=len(edges),androidTargetsDirect=len(targets),topologicalCount=len(topo),**defects)
    print(key,s,flush=True)
    assert len(rows)==len(ix)==len(topo)==460 and not any(defects.values())
    return {r['label']:r for r in rows}, edges, targets, s

views={key:observe(key,p) for key,p in repos.items()}
summary={key:values[-1] for key,values in views.items()}
for x,y in [('base','before'),('before','fixed'),('base','fixed')]:
    name=x+'-to-'+y
    a,E,u,_=views[x]; b,F,v,_=views[y]
    diff=dict(added=F-E,removed=E-F,unchanged=E&F)
    table(name+'.csv',['change','consumer','producer'],[(tag,c,p) for tag,pairs in diff.items() for c,p in sorted(pairs)])
    delta=dict(**{tag:len(pairs) for tag,pairs in diff.items()},addedDirect=sorted(v-u),removedDirect=sorted(u-v),
               changedLabels=sorted(a.keys()^b.keys()),sameOrder=list(a)==list(b),
               changedTests=sorted(k for k in a.keys()&b.keys() if a[k]['tests']!=b[k]['tests']))
    summary[name]=delta;print(name,{k:delta[k] for k in ('added','removed','unchanged','changedLabels','sameOrder','changedTests')})
    assert delta['sameOrder'] and not delta['changedTests']

original='STAGE2_ORIGINAL_EDGE_GROUPS'; common='STAGE2_PREFIX_CONSUMER_GROUPS'
negative='STAGE2_NON_CONSUMER_GROUPS'; artifact='STAGE2_ARTIFACT_CONSUMER_GROUPS'; extra='STAGE2_EXTRA_PREFIX_READERS'
a,old,old_direct,_=views['before']; b,new,new_direct,_=views['fixed']
pre=declarations(repos['before']); post=declarations(repos['fixed'])
assert set(post)==set(pre)|{extra} and all(post[k]==v for k,v in pre.items())
assert all(len(v)==len(set(v)) for v in post.values())
assert set(pre[original])==views['base'][2]
assert len(pre[common])==34 and len(pre[negative])==99 and not set(pre[common])&set(pre[negative])
assert not set(post[extra]) & (set().union(*pre.values())|{'rg-inputs'})
with (root/'review/review-18.csv').open(encoding='utf-8-sig') as f: audit=list(csv.DictReader(f))
known={'plugin-generation-boundaries-'+k for k in ('strict','plain')}
assert len(audit)==18 and not known & {r['label'] for r in audit} and all(r['verdict']!='UNRESOLVED' for r in audit)
approved=known | {r['label'] for r in audit if r['verdict']=='KEEP'}
assert set(post[extra])==approved
assert new-old=={(k,PRODUCER) for k in approved} and not old-new
assert {k for k,v in b.items() if v.get('extra',{}).get('DSH_PREFIX')==TARGET}==approved
assert set(a)==set(b)
for k in a:
    assert {f:v for f,v in a[k].items() if f not in ('needs','call')}=={f:v for f,v in b[k].items() if f not in ('needs','call')},k
    assert b[k]['needs']==a[k]['needs']+([PRODUCER] if k in approved else []),k
    if k not in approved: assert a[k]==b[k],k
# Check every syntax change in runner is an append at an audited site, not just edge counts.
sites={a[k]['site'] for k in approved}; tree=ast.parse((repos['fixed']/RUNNER).read_text()); seen=set()
for n in ast.walk(tree):
    if isinstance(n,ast.Call) and isinstance(n.func,ast.Attribute) and n.func.attr=='node_tests' and n.lineno in sites:
        value=next(kw.value for kw in n.keywords if kw.arg=='needs'); assert ast.literal_eval(value.elts[-1])==PRODUCER
        value.elts.pop();seen.add(n.lineno)
assert seen==sites and ast.dump(tree)==ast.dump(ast.parse((repos['before']/RUNNER).read_text()))
assert len({sha(p/COVERAGE) for p in repos.values()})==1
before_obs=json.loads((root/'review/observed-before.json').read_text())
assert list(a.values())==before_obs['rows'] and all(sha(repos['before']/f)==h for f,h in before_obs['sha256'].items())
summary['scope']=dict(approvedLabels=sorted(approved),sites=sorted(sites),differentSites=len(sites),unchangedRows=len(b)-len(approved),
    onlyAuditedNeedsAppended=True,unchangedCoverage=True,preReviewObservationMatches=True,
    commonGroupsWithNoTargetAdded=sorted(k for k,v in b.items() if v.get('common') and k not in new_direct),
    previousListsUnchanged=True,baseMatchesOriginals=True,nonConsumerEdges=sorted(set(post[negative]) & new_direct))
for name,d,actual in [('before',pre,old_direct),('fixed',post,new_direct)]:
    declared=set(d[original])|set(d[common])|set(d[artifact])|set(d.get(extra,[]))|{'rg-inputs'}
    check=dict(listSizes={k:len(v) for k,v in d.items()},declaredCount=len(declared),actualCount=len(actual),
               symmetricDifference=sorted(declared^actual),declared=sorted(declared),actual=sorted(actual),
               approvedReadersOmitted=sorted(approved-actual),unwantedNonConsumerEdges=sorted(set(d[negative])&actual))
    save(name+'-contract.json',check)
    print(name,'contract:',check['listSizes'],'direct/declared',len(actual),len(declared),'difference',check['symmetricDifference'],'missing approved',len(approved-actual),'non-consumer edges',len(set(d[negative])&actual))
    assert actual==declared and not set(d[negative])&actual
assert not old_direct&approved and approved<=new_direct
u0=unit(repos['before']); u1=unit(repos['fixed'])
assert u0.keys()<=u1.keys() and all(not (u0[k]-u1[k]) for k in u0)
summary['unitMethodComparison']=dict(before=len(u0),after=len(u1),added=sorted(u1.keys()-u0.keys()),
    removed=sorted(u0.keys()-u1.keys()),originalAssertionCalls=sum(sum(c.values()) for c in u0.values()),
    fixedAssertionCalls=sum(sum(c.values()) for c in u1.values()),missingOriginalAssertionCalls=[])
print('scope:',len(approved),'labels',len(sites),'sites, unchanged:',len(b)-len(approved),summary['unitMethodComparison'])
save('graph.json',summary)
table('delta-only.csv',['consumer','producer','site','mode','oldNeeds','newNeeds'],
      [(k,p,a[k]['site'],a[k]['mode'],';'.join(a[k]['needs']),';'.join(b[k]['needs'])) for k,p in sorted(new-old)])
