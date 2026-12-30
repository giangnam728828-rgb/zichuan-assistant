#!/usr/bin/env python3
"""Only run the original Python planners, no SDK, pub, Flutter test or unshare."""
import subprocess as sp, hashlib,os,sys,csv,ast,json,datetime as dt
from pathlib import Path
assert __debug__
W=Path.cwd().resolve(); E=W/'evidence';F=E/'flutter';S=Path('/root/za-fix001.UaqkS3J3');head=S/'before'; base=S/'base'; scratch=W/'planner';scratch.mkdir()
def save(p,x):p.write_text(json.dumps(x,indent=2,ensure_ascii=False)+'\n')
def digest(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def git(root,*args):return sp.check_output(['git','--no-optional-locks','-C',str(root),*args]).decode().strip()
assert git(base,'rev-parse','HEAD:app')==git(head,'rev-parse','HEAD:app')
res={}; percase=[]; env={'PATH':'/usr/bin:/bin','LC_ALL':'C.UTF-8','LANG':'C.UTF-8','TZ':'Asia/Shanghai','PYTHONDONTWRITEBYTECODE':'1'}
# plan() only reads test. The unmodified --shard CLI writes to NEW private test/_bundles directories outside all app roots.
for side,src in [('Base',base),('Head',head)]:
 dest=F/side;dest.mkdir();app=src/'app'; tool=app/'tool/bundle_tests.py'; assert not (app/'test/_bundles').exists()
 def execute(label,argv,cwd):
  p=sp.run(argv,cwd=cwd,capture_output=True,env=env);(dest/(label+'.stdout')).write_bytes(p.stdout);(dest/(label+'.stderr')).write_bytes(p.stderr);save(dest/(label+'.invocation.json'),dict(argv=argv,cwd=cwd.as_posix(),exit=p.returncode,scope='Python planning only; NOT Flutter tests'));p.check_returncode();return p.stdout.decode()
 js=execute('discovery',[sys.executable,'-I','-B','-c',"import sys,json;sys.path.insert(0,'tool');import bundle_tests; s,b=bundle_tests.plan(); print(json.dumps(dict(solo=list(map(str,s)),bundles={str(p):list(map(str,ms)) for p,k,ms in b})))"],app);d=json.loads(js);units=d['bundles']|{p:[p] for p in d['solo']};files=[x for u in units.values() for x in u];assert len(files)==len(set(files))
 paths=git(src,'ls-tree','--name-only','-r','HEAD','app/test').splitlines();assert set(files)=={p[4:] for p in paths if p.endswith('_test.dart')};assert all(not (src/p).is_symlink() for p in paths)
 groups={};seen=[]
 for i in range(4):
  root=scratch/(side+str(i));root.mkdir();out=root/'test/_bundles';assert out.resolve()==scratch/(side+str(i))/'test/_bundles' and not out.exists() and not out.is_symlink()
  for f in paths:
   p=root/f[4:];p.parent.mkdir(exist_ok=True,parents=True);p.symlink_to(src/f)
  assert not out.exists() and not out.is_symlink() and not (root/'test').is_symlink()
  targets=execute('planner'+str(i),[sys.executable,'-I','-B',str(tool),'--shard',str(i)+'/4'],root).splitlines();assert targets and len(set(targets))==len(targets)
  members={k:units[k] for k in targets}; seen+=targets
  groups[i]=dict(targets=len(targets),bundles=sum(k in d['bundles'] for k in targets),members=sum(len(x) for x in members.values()),membership=members,generated={k:digest(root/k) for k in targets if k in d['bundles']});percase.append(dict(side=side,sha=git(src,'rev-parse','HEAD'),shard=i,plannedTargets=len(targets),plannedMembers=groups[i]['members'],cloudStatus='CLOUD_NOT_RUN',exit=None,initialFailure=None,retry=None,testIds=None,stack=None,goldenResult=None,stdout=None,stderr=None))
 assert len(seen)==len(set(seen))==len(units) and set(seen)==set(units)
 save(dest/'members.json',groups);res[side]={'files':len(files),'bundles':len(d['bundles']),'solo':len(d['solo']),'plannedTargets':len(seen),'groups':{k:[v['targets'],v['members']] for k,v in groups.items()},'planHash':digest(dest/'members.json'),'appTree':git(src,'rev-parse','HEAD:app'),'plannerSha256':digest(tool),'pubspecLockSha256':digest(app/'pubspec.lock')}
assert res['Base']==res['Head'];print(res,flush=True)
save(F/'pair.json',dict(staticResult='STATIC_VERIFIED',planEqual=True,planning=res,required=['Ubuntu 24.04','Flutter stable 3.50.1','Temurin 21','fonts-noto-cjk + fonts-noto-cjk-extra','DSH_TEST_FONT_DIR via fc-match','C.UTF-8','Asia/Shanghai','pub get --enforce-lockfile','planner validation before test'],cloudStatus='CLOUD_NOT_RUN',baseShardsExecuted=0,headShardsExecuted=0,pairedTestIds=0,classification='UNRESOLVED',bothFailed=None,headOnlyFailed=None,baseOnlyFailed=None,bothPassed=None,shards=percase))
G=E/'guest';guest=head/'tooling/ohos/tests/guest-mounts.test.py'; tree=ast.parse(guest.read_text());required=[]; fields=[]
for t in ast.walk(tree):
 if isinstance(t,ast.Call) and isinstance(t.func,ast.Attribute) and t.func.attr=='add_argument' and any(k.arg=='required' and ast.literal_eval(k.value) for k in t.keywords):required.append(ast.literal_eval(t.args[0]))
 if isinstance(t,ast.Assign) and isinstance(t.targets[0],ast.Name) and t.targets[0].id=='expected':fields=list(ast.literal_eval(t.value))
assert required==['--source'] and len(fields)==9
checks=['absent','valid']+['invalid-%d'%n for n in range(11)]+['too-many','not-a-list']+['namespace:'+k for k in fields];assert len(checks)==24
save(G/'scope.json',dict(status='CLOUD_NOT_RUN',static='STATIC_VERIFIED',sourceSHA256=digest(guest),preflight={'argv':['unshare','-Urm','/usr/bin/true'],'unprivilegedRequired':True,'status':'CLOUD_NOT_RUN','exit':None,'stdout':None,'stderr':None},taskArgv=['python3','-B','tooling/ohos/tests/guest-mounts.test.py'],cliGap='--source required by argparse at 123; --output mandatory for non-child at 130-131. Without them the parent would fail argument parsing; not an observed test result.',registeredTemplate=['<sys.executable>','-I','-B','<source>/tooling/ohos/tests/guest-mounts.test.py','--source','<source>/runtime/ohos/linux/guest-agent.py','--output','<new-out>/linux-guest-mounts'],registeredAt='tooling/ohos/run-gates.py:407-408,685',exit=None,policyDenialObserved=None,checks=[{'case':k,'status':'CLOUD_NOT_RUN','observed':None} for k in checks]))
print('Guest static cases:',len(checks),'executed: 0')
