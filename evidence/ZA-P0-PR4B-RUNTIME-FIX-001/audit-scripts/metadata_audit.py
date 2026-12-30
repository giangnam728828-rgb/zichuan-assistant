from build import *
import difflib
D=E/'07-metadata'
meta='etc/dsh-app/runtime.json'
js={'opt/dsh/node_modules/@deepseek-ai/'+s for s in ['cordis-plugin-loader/lib/index.js','dsh/lib/profile-boot-e2mS45fC.js']}
def read(p):return json.loads(p.read_bytes())
def compare_tars():
 def record(t,m):
  common=[m.type.decode(),m.mode,m.uid,m.gid,m.mtime,m.linkname]
  if m.isfile():common.extend([m.size,hashlib.file_digest(t.extractfile(m),'sha256').hexdigest()])
  return common
 old={};changes={};files=0
 with tarfile.open(O/'rootfs.tar','r:') as t:
  for m in t:
   assert m.name not in old
   old[m.name]=record(t,m)
 assert len(old)==58794
 with tarfile.open(tar,'r:') as t:
  for m in t:
   a=old.pop(m.name);b=record(t,m);files+=int(m.isfile())
   if a!=b: changes[m.name]=[a,b]
 assert not old and files==49268
 put(E/'07-tar-comparison.json',dict(date=now(),entries=58794,files=files,changes=changes));print('compared two whole tars:',files,list(changes));assert set(changes)==js|{meta} and all(a[:6]==b[:6] for a,b in changes.values())
 for i,idx in enumerate([O/'evidence/03-build/engine-sha.json',g/'engine-sha.json']):
  hashes=read(idx);assert all(v[i][-1]==hashes[k] for k,v in changes.items())
def version(home,manifest):
 rt=home/'repo/runtime';src=rt/'.cache';suite=home/'repo/dsh-suite';h=hashlib.sha256()
 for folder,dirs,files in os.walk(suite):
  dirs.sort()
  for name in sorted(files):
   # build-runtime.sh:108 uses a literal backslash and digit 0 in the quoted heredoc.
   path=P(folder)/name;h.update(path.relative_to(suite).as_posix().encode()+bytes([92,48]));h.update(b'L'+os.readlink(path).encode() if path.is_symlink() else path.read_bytes())
 cachefiles=[x['path'] for x in read(g/'download-cache.json')];ordered=[src/cachefiles[i] for i in [0,1,6]];debs=[P(s) for s in (rt/'.work'/abi/'extra-debs.txt').read_text().splitlines()];assert len(debs)==187 and all(x.resolve().is_relative_to(src) for x in debs)
 paths=ordered+debs+[src/cachefiles[i] for i in [3,4,5]]+[home/'repo'/lock,rt/'locks/pnpm-11.28.5/package-lock.json']
 hashes=[digest(p) for p in paths]+[h.hexdigest(),digest(rt/'compatibility/approved-base-transitions.json')]
 opts='r16 arm64-v8a 0.2.2-rc.1 24.22.1 11.28.5 24.04.5 xz 6 4 1 1767225600 0'
 stream=('\n'.join([opts]+hashes)+'\n').encode()+sp.check_output(['python3','-I','-B',rt/'lib/android_recipe.py','--dsh-version','0.2.2-rc.1'],cwd=rt)
 build='r16-dsh0.2.2-rc.1-node24.22.1-ubuntu24.04.5-'+sha(stream)[:12]
 print('recomputed',build,'manifest',manifest['runtimeVersion']);assert build==manifest['runtimeVersion'] and manifest['build']['inputsSha256_12']==sha(stream)[:12];return stream

def verify():
 old=O/'rootfs'/meta;new=root/meta;before=read(old);after=read(new);a=read(E/'00-gate/manifest.json');b=read(g/'archive-manifest.json');prev=read(O/'evidence/03-build/engine-sha.json');cur=read(g/'engine-sha.json');assert prev[meta]==digest(old) and cur[meta]==digest(new)
 assert old.read_bytes()==(json.dumps(before,indent=2,sort_keys=True)+'\n').encode();assert set(before)==set(after);assert {k for k in before if before[k]!=after[k]}=={'runtimeVersion','dshPatches'}
 prior=version(O,a);current=version(R,b);assert prior.splitlines()[:198]==current.splitlines()[:198]
 assert before['runtimeVersion']==a['runtimeVersion'] and before['dshPatches']==a['dshPatches'];assert a['dshPatches']+['suite-identity.diff','profile-lifetime.diff']==b['dshPatches']==read(repo/'runtime/patches/pins.json')['targetSets']['android']==read(repo/'runtime/.work'/abi/'dsh-patches.json')
 expected=dict(before,runtimeVersion=b['runtimeVersion'],dshPatches=b['dshPatches']);assert new.read_bytes()==(json.dumps(expected,indent=2,sort_keys=True)+'\n').encode()
 for name,raw in [('before-stream.txt',prior),('after-stream.txt',current),('before.json',old.read_bytes()),('after.json',new.read_bytes())]:put(D/name,raw)
 put(D/'metadata.diff',''.join(difflib.unified_diff(old.read_text().splitlines(True),new.read_text().splitlines(True),'previous/'+meta,'new/'+meta)).encode());put(D/'verified.json',dict(checked=now(),old=digest(old),new=digest(new),oldVersion=before['runtimeVersion'],newVersion=after['runtimeVersion'],changed=['dshPatches','runtimeVersion'],beforeInput=sha(prior),afterInput=sha(current),byteExact=True));print('exact generated metadata; no other fields changed')
if __name__=='__main__':(compare_tars if sys.argv[1]=='tars' else verify)()
