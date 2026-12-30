from build import *
from make import rt, pdir, G, ver, prefix, loader, profile
import difflib

def verify():
 d=E/'07-chain';pins=json.loads((pdir/'pins.json').read_bytes());selected=rt['select_dsh_patches'](pins,str(pdir),'android')[0];assert selected==pins['targetSets']['android'] and len(selected)==156;wk=repo/'runtime/.work'/abi;inputs=wk/'dsh-prefix';diff=b'';patches=b'';sources=json.loads((G/'sources.json').read_bytes());h=json.loads((g/'engine-sha.json').read_bytes());before=json.loads((O/'evidence/03-build/engine-sha.json').read_bytes());assert before.keys()==h.keys();changed=[k for k in h if before[k]!=h[k]];print('archive engine changes',changed);
 # The two JS changes remain exact; the generated build manifest must be
 # independently reproduced (both versions) and the entire tar diff checked.
 meta='etc/dsh-app/runtime.json'
 expected={'opt/dsh/'+prefix+x for x in (loader,profile)}
 assert set(changed)==expected|{meta}
 whole=json.loads((E/'07-tar-comparison.json').read_bytes())
 gen=json.loads((E/'07-metadata/verified.json').read_bytes())
 assert set(whole['changes'])==set(changed) and whole['entries']==58794 and whole['files']==49268
 for k,(a,b) in whole['changes'].items():
  assert a[:6]==b[:6] and a[-1]==before[k] and b[-1]==h[k]
 assert gen['byteExact'] and gen['changed']==['dshPatches','runtimeVersion']
 assert gen['old']==before[meta]==digest(O/'rootfs'/meta)==digest(E/'07-metadata/before.json')
 assert gen['new']==h[meta]==digest(root/meta)==digest(E/'07-metadata/after.json')
 for side in ('before','after'):
  info=json.loads((E/'07-metadata'/(side+'.json')).read_bytes()); result=digest(E/'07-metadata'/(side+'-stream.txt'))
  assert gen[side+'Input']==result and info['runtimeVersion'].endswith('-'+result[:12])
 assert digest(root/entry)==digest(repo/'dsh-suite/lib/index.js')==h[entry]==before[entry]
 put(d/'engine-changes.json',{k:dict(old=before[k],new=h[k]) for k in changed})
 for f in ['dsh-patch-target.json','dsh-patches.json']:put(d/f,(wk/f).read_bytes())
 assert json.loads((wk/'dsh-patches.json').read_bytes())==selected
 chain={}
 for name in (loader,profile):
  rel=prefix+name;path='opt/dsh/'+rel;src=sources[path];npm=(G/'npm'/name).read_bytes();data=npm;rows=[];assert sha(data)==src['npm']
  for pos,key in enumerate(selected,1):
   rules=pins['patches'][key][ver];
   if rel not in rules:continue
   patch=(pdir/key).read_bytes();put(d/'patches'/key,patch);chunks=dict(rt['parse_unified_diff'](patch.decode()))[rel];pin=rules[rel];assert pin['before']==sha(data);old=data;data=rt['apply_hunks'](old.decode(),chunks,key).encode();assert sha(data)==pin['after'];rows.append(dict(order=pos,patch=key,sha256=sha(patch),hunks=len(chunks),**pin))
   if key in pins['profileBuild']['patches']:
    assert src['baseline']==sha(old) and pins['profileBuild']['patches'][key]==sha(patch)
    patches+=''.join(difflib.unified_diff(old.decode().splitlines(True),data.decode().splitlines(True),'a/'+rel,'b/'+rel)).encode()
  assert data==(inputs/rel).read_bytes()==(root/path).read_bytes() and sha(data)==h[path];put(d/'result'/name,data);diff+=''.join(difflib.unified_diff(npm.decode().splitlines(True),data.decode().splitlines(True),'a/'+rel,'b/'+rel)).encode();chain[path]=dict(**src,steps=rows,independentReplay=sha(data),builtPrefix=digest(inputs/rel),tarMember=h[path],extracted=digest(root/path));print(path,rows)
 assert sha((root/y).read_bytes())=='b329a2551fe857f30dcb2bce92a49c1f690b6adcbf397fee46a10b4a7932b97f';put(d/'npm-to-final.diff',diff);put(d/'prior-to-final.diff',patches);put(d/'chain.json',chain)
 for f in ['pins.json','series']:put(d/f,(pdir/f).read_bytes())
 assert digest(repo/lock)==sha(git(repo,'show',H+':'+lock));put(d/'locked-package-lock.json',(repo/lock).read_bytes())

def probe():
 d=E/'05-checks';staging=R/'pins-check';staging.mkdir();base=O/'repo/runtime/.work/arm64-v8a/dsh-prefix';pins=json.loads((pdir/'pins.json').read_bytes());allpaths={rel for n in pins['patches'].values() for rel in n[ver]};
 for rel in allpaths:put(staging/rel,(base/rel).read_bytes())
 for mode in ['diff-tamper','policy-tamper','android','idempotent','ohos']:
  pd=pdir;target='ohos' if mode=='ohos' else 'android';ok=0
  if mode.endswith('tamper'):
   pd=R/mode;shutil.copytree(pdir,pd);ok=1
   if mode.startswith('diff'):
    with (pd/'suite-identity.diff').open('ab') as f:f.write(b'\n')
   else:
    obj=json.loads((pd/'pins.json').read_bytes());obj['profileBuild']['suite']['version']='9.9.9';(pd/'pins.json').write_text(json.dumps(obj))
  cmd=['python3','-I','runtime/lib/rtbuild.py','patch-dsh','--target',target,'--prefix',str(staging),'--patches',str(pd),'--dsh-version',ver];t=now();ret=sp.run(cmd,cwd=repo,capture_output=True);put(d/mode/'stdout',ret.stdout);put(d/mode/'stderr',ret.stderr);put(d/mode/'result.json',dict(argv=cmd,start=t,end=now(),exit=ret.returncode));print(mode,ret.returncode,ret.stderr[-320:]);assert ret.returncode==ok
  if ok:assert b'mismatch' in ret.stderr and all(digest(staging/rel)==digest(base/rel) for rel in allpaths)
  else:
   final={rel:pin['after'] for n in pins['targetSets'][target] for rel,pin in pins['patches'][n][ver].items()};assert all(digest(staging/k)==v for k,v in final.items());put(d/mode/'hashes.json',final)
 # Run the shipped tests, including the conditional pristine fs-local case.
 pkg='node_modules/@deepseek-ai/dsh-fs-local';sri=json.loads((repo/lock).read_bytes())['packages'][pkg]['integrity'];h=base64.b64decode(sri.split('-')[1]).hex();f=O/'repo/runtime/.cache/npm/_cacache/content-v2/sha512'/h[:2]/h[2:4]/h[4:];assert hashlib.sha512(f.read_bytes()).hexdigest()==h
 with tarfile.open(f,'r:gz') as a:put(R/'fs-local.js',a.extractfile('package/lib/index.js').read())
 env={'PATH':os.environ['PATH'],'DSH_FS_LOCAL_ORIGINAL_JS':str(R/'fs-local.js'),'HOME':str(R),'LANG':'C.UTF-8'}
 for name in ['test_patch_dsh.py','test_runtime_layers.py']:run('05-checks/'+name,['python3','-B','-m','unittest','discover','-s','runtime/tests','-p',name,'-v'],repo,env)
if __name__=='__main__':(probe if sys.argv[1]=='probe' else verify)()
