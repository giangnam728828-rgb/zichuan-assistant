#!/usr/bin/env python3
"""Run from new work root. Freeze a byte-verified plain-tree candidate. No checkout or Git write."""
from pathlib import Path
import subprocess as sp, json, os, hashlib, shutil, csv, platform, datetime, sys
assert __debug__
W=Path.cwd().resolve(); E=W/'evidence'; B=E/'baseline'; C=W/'candidate'; S=Path('/root/za-fix001.UaqkS3J3')
gh=json.loads((B/'github-selected.json').read_text()); pr=gh['pr5']; files=['tooling/ohos/run-gates.py','tooling/ohos/tests/run-gates.test.py']
def sha(x):return hashlib.sha256(x).hexdigest()
def dump(p,x):p.write_text(json.dumps(x,ensure_ascii=False,indent=2)+'\n')
def git(root,*a):return sp.check_output(['git','--no-optional-locks','-C',str(root),*a])
def now():return datetime.datetime.now(datetime.timezone.utc).isoformat()
def probe():
 facts={}
 for name in ['base','before','fixed']:
  root=S/name; d=facts[name]={'head':git(root,'rev-parse','HEAD').decode().strip(),'tree':git(root,'rev-parse','HEAD^{tree}').decode().strip(),'status':git(root,'status','--porcelain=v1','--untracked-files=all').decode().splitlines(),'hashes':{f:sha((root/f).read_bytes()) for f in files}}
  assert d['head']==pr['baseOid' if name=='base' else 'headOid'] and d['tree']==gh['baseTree' if name=='base' else 'headTree']
  assert d['status']==([' M '+f for f in files] if name=='fixed' else [])
 assert git(S/'before','rev-parse','HEAD^').decode().strip()==gh['headParent']
 assert git(S/'before','diff','--name-only',pr['baseOid'],pr['headOid']).decode().splitlines()==pr['paths']
 diff=git(S/'fixed','diff','--no-ext-diff','--full-index','--binary');facts['fullIndexDiffSHA256']=sha(diff)
 assert sha(diff)=='8428fb3cc86b9b7e70838fdc2220ec9e729e8a4d666e9086171355a111bbbac8' and diff==(S/'evidence/patch/fix.diff').read_bytes()
 assert list(facts['fixed']['hashes'].values())==['dd3e78db3372582cc3244e8e54f05cf755d929b063059cbf44564e35e91a1320','5ae5a96d165f526ac99c590bfcd97efa439c0b42a6b5757d07662bd7555a27fd']
 for path,oid in gh['headObjects'].items():
  value=git(S/'before','ls-tree','HEAD','--',path).split();assert (value[2].decode() if value else None)==oid
 facts['objectsComparedToAPI']=len(gh['headObjects']); facts['changedBetweenBaseAndHead']=pr['paths'];facts['oldEvidenceCommit']=git('/root/za-gh-evidence-upload.Du2s1I/work','rev-parse','HEAD').decode().strip();assert facts['oldEvidenceCommit']==gh['evidenceCommit']
 old=Path('/sdcard/Download/知川助手/ZA-P0-PR5-STAGE2-INDEPENDENT-VERIFY-003-RECOVERY-20261230.zip'); facts['oldZipSHA256']=sha(old.read_bytes());assert facts['oldZipSHA256']=='8ca2ff80e14bec70e37fcb2a926b5b5cbd95b225e3ef4e73b9b527455804344f'
 return facts

def snapshot(create):
 paths={};tree=git(S/'fixed','ls-tree','-rz','HEAD').split(b'\0');
 if create:C.mkdir()
 for entry in tree:
  if not entry: continue
  entry,f=entry.split(b'\t',1); mode,kind,oid=entry.decode().split();f=f.decode(); assert kind=='blob' and mode in ['100755','100644']
  dest=C/f; src=S/'fixed'/f; assert not src.is_symlink() and not dest.is_symlink() and dest.resolve().is_relative_to(C)
  if create:
   dest.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(src,dest); dest.chmod(0o555 if mode=='100755' else 0o444)
  data=dest.read_bytes(); assert data==src.read_bytes() and not dest.stat().st_mode&0o222
  assert (hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()!=oid)==(f in files),f
  paths[f]=sha(data)
 if create:
  for d,_,_ in os.walk(C,topdown=False):Path(d).chmod(0o555)
 for d,folders,fs in os.walk(C):
  assert not Path(d).stat().st_mode&0o222
  for x in fs:assert (Path(d)/x).relative_to(C).as_posix() in paths
 return paths
if __name__=='__main__':
 after='--after' in sys.argv; stage='after' if after else 'before';started=now();facts=probe();paths=snapshot(not after);manifest=''.join(d+'  '+p+'\n' for p,d in sorted(paths.items()))
 if after:
  assert manifest==(B/'candidate.sha256').read_text();assert facts==json.loads((B/'before.json').read_text())['sealed']
 else:
  (B/'candidate.sha256').write_text(manifest)
  dump(E/'cloud/local-only.json',{'time':now(),'system':platform.system(),'machine':platform.machine(),'kernel':platform.release(),'python':platform.python_version(),'nodeLocalOnly':sp.check_output(['node','--version'],text=True).strip(),'localFlutter':shutil.which('flutter'),'cloudIdentity':None,'suitableForWorkflow':False,'scope':'Local inspection and controlled Python dependency injections only; no Node test, Flutter test or unshare.'})
  R=E/'runtime'; locks=C/'runtime/locks/dsh-0.2.2-rc.1'; lock=json.loads((locks/'package-lock.json').read_text());assert lock['packages']['node_modules/@deepseek-ai/dsh']['version']=='0.2.2-rc.1'
  pins=json.loads((C/'runtime/patches/pins.json').read_text()); patches=pins['targetSets']['android'];assert len(patches)==len(set(patches))==154
  series=[s.strip() for s in (C/'runtime/patches/series').read_text().splitlines() if s.strip() and not s.startswith('#')]; assert [s for s in series if s in patches]==patches
  with (R/'android-patch-order.csv').open('w') as f:
   w=csv.writer(f);w.writerow(['order','name','sha256','pinnedPathsForDSH','application']);
   for i,p in enumerate(patches,1):w.writerow([i,p,paths['runtime/patches/'+p],len(pins['patches'][p]['0.2.2-rc.1']),'CLOUD_NOT_RUN'])
  # This is a static tracked-object list only. No claim of Workflow filesystem re-discovery.
  inventory=sorted((p for p in paths if p.startswith('runtime/tests/') and p.endswith('.test.mjs')),key=os.fsencode);assert len(inventory)==434
  with (R/'inventory-static.csv').open('w') as f:
   w=csv.writer(f);w.writerow(['file','sha256','status','exit','processSample','historicWatch']);
   for p in inventory:w.writerow([p,paths[p],'CLOUD_NOT_RUN','','','WATCH' if p in ('runtime/tests/ohos/lifecycle-independent-activity.test.mjs','runtime/tests/ohos/linux-activity.test.mjs') else ''])
  statuses=['Ubuntu 24.04 identity','setup Node 24.22.1','npm ci --prefix','patch-dsh android','GITHUB_ENV / export DSH_PREFIX','symlink creation','test -n','test -f','test -L','readlink equality','node env print','require.resolve','Workflow discovery + count assertion','node --test --test-concurrency=2','process sampling']
  dump(R/'scope.json',{'schema':1,'staticStatus':'STATIC_VERIFIED','staticInventory':len(inventory),'androidSelected':len(patches),'patchesApplied':None,'requestedNode':'24.22.1','lockedDSH':'0.2.2-rc.1','lockFiles':{k:v for k,v in paths.items() if k.startswith('runtime/locks/dsh-0.2.2-rc.1/') or k in ['runtime/patches/pins.json','runtime/patches/series','runtime/lib/rtbuild.py']},'cloudSteps':[dict(step=k,status='CLOUD_NOT_RUN',exit=None,stdout=None,stderr=None) for k in statuses],'nodeFileExecutions':0,'passRequested':False})
  shutil.copyfile(C/'.github/workflows/phase0-pr5-complete-ci-gates.yml',E/'cloud/original-workflow.txt')
 record={'startedUTC':started,'endedUTC':now(),'sealed':facts,'candidateFiles':len(paths),'manifestSHA256':sha(manifest.encode()),'readOnlyModes':'directories 0555, files 0444/0555, not a kernel sandbox'};dump(B/(stage+'.json'),record);print(stage,record['candidateFiles'],record['manifestSHA256'])
