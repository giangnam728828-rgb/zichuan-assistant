from gate import *
def run(key,args,cwd,env=None):
 d=E/key;d.mkdir(parents=True);t=now();print(t,args,flush=True)
 with (d/'stdout').open('xb') as out,(d/'stderr').open('xb') as err:r=sp.run(args,cwd=cwd,env=env,stdout=out,stderr=err)
 put(d/'result.json',dict(cmd=args,cwd=str(cwd),env=env,start=t,end=now(),exit=r.returncode));print(now(),'exit',r.returncode,flush=True);r.check_returncode()

import shutil,tarfile,posixpath
old=P('<BUILD_INPUT_ROOT>');out=R/'runtime-output';cache=repo/'runtime/.cache';abi='arm64-v8a';arch=out/abi/'assets/runtime/rootfs-arm64-v8a.tar.xz';root=R/'rootfs';tar=R/'rootfs.tar';g=E/'06-build';entry='opt/dsh/node_modules/zichuan-suite/lib/index.js';y='etc/dsh-app/dsh-web.patch.yml'
def digest(p):
 with p.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def snapshot():return {k:digest(repo/k) for k in sp.check_output(['git','ls-files','-z','--cached','--others','--exclude-standard','--','runtime','dsh-suite',':!runtime/tests'],cwd=repo).decode().split('\0') if k}
def env():
 e=json.loads((old/'tool-env.json').read_bytes());assert set(e)=={'PATH','LD_LIBRARY_PATH','MAGIC','LANG','HOME','TMPDIR'};e.update(HOME=str(R/'buildhome'),TMPDIR=str(R/'buildtmp'),RUNTIME_OUT=str(out),TZ='Asia/Taipei');return e
if __name__=='__main__':
 if sys.argv[1]=='build':
  assert not out.exists() and not (repo/'runtime/.work').exists() and not cache.exists() and repo.resolve()==repo and repo.parent==R
  assert sp.check_output(['git','rev-parse','HEAD'],cwd=repo).decode().strip()==L and sp.check_output(['git','branch','--show-current'],cwd=repo).decode().strip()==br
  assert set(sp.check_output(['git','diff','--name-only'],cwd=repo).decode().splitlines())=={'runtime/lib/rtbuild.py','runtime/patches/pins.json','runtime/patches/series','runtime/tests/run-suite-profile.py','runtime/tests/suite-profile.mjs'}
  before=snapshot();assert digest(repo/'dsh-suite/lib/index.js')=='9a6bc76a36c80b7bddccd9721d88b3d6d632c87f3be4ab2942c225a935a44b07';assert before['runtime/locks/dsh-0.2.2-rc.1/package-lock.json']=='9809a7a64fd5d40df441a30fb4407c037802162d75e8a8e39dc0ef2569bec2ab';put(g/'source.json',before)
  src=old/'build-1/source/runtime/.cache';frozen=json.loads((old/'evidence/05-build-1/cache.json').read_bytes());assert len(frozen)==195
  for rec in frozen:
   name=rec['path'];assert (src/name).resolve()==src/name and (src/name).is_relative_to(src) and '..' not in P(name).parts and digest(src/name)==rec['sha256'];dest=cache/name;dest.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(src/name,dest)
  put(g/'download-cache.json',frozen);pool=src/'npm/_cacache';assert not any(p.is_symlink() for p in pool.rglob('*'));shutil.copytree(pool,cache/'npm/_cacache');print('Checked raw downloads and staged cache only; npm ci uses original locks',flush=True)
  e=env();P(e['HOME']).mkdir();P(e['TMPDIR']).mkdir()
  for t in [out,out/abi,repo/'runtime/.work',cache/'host-node',cache/'ubuntu/dists-arm64']:
   assert not t.exists() and t.resolve()==t and t.is_relative_to(R)
  run('06-build/host',['node','-v'],repo,e);run('06-build/assemble',['runtime/build-runtime.sh',abi],repo,e);after=snapshot();assert before==after;put(g/'after.json',after)
 if sys.argv[1]=='unpack':
  assert not root.exists() and not tar.exists();meta=json.loads((arch.parent/'manifest.json').read_bytes());assert [meta['nodeVersion'],meta['dshVersion']]==['24.22.1','0.2.2-rc.1'];assert digest(arch)==meta['rootfsSha256'];put(g/'archive-manifest.json',meta);put(g/'build-report.json',(out/abi/'build-report.json').read_bytes());put(g/'index.json',(out/'manifest.json').read_bytes());cmd=['xz','-dc',str(arch)];start=now()
  with tar.open('xb') as f:ret=sp.run(cmd,stdout=f,stderr=sp.PIPE)
  put(g/'xz.json',dict(cmd=cmd,stdout=str(tar),exit=ret.returncode,stderr=ret.stderr.decode(),start=start,end=now()));assert not ret.returncode and digest(tar)==meta['tarSha256'];names={};hashes={}
  with tarfile.open(tar,'r:') as t:
   for m in t:
    n=m.name;assert n==posixpath.normpath(n) and n not in names and n not in ['.','..'] and not n.startswith('/') and '..' not in P(n).parts and not m.mode & 0o6000,n
    if m.issym():
     z=posixpath.normpath(posixpath.join(posixpath.dirname(n),m.linkname));assert not z.startswith(('/','../')) and z!='..';names[n]='link'
    elif m.isdir():names[n]='dir'
    else:
     assert m.isreg();names[n]='file'
     if n.startswith(('opt/dsh/','opt/dsh-go/','opt/node/bin/','etc/dsh-app/')):hashes[n]=hashlib.file_digest(t.extractfile(m),'sha256').hexdigest()
   for n in names:
    assert all(names[str(p)]=='dir' for p in P(n).parents if str(p)!='.')
  root.mkdir();run('06-build/extract',['tar','--extract','--no-same-owner','--no-same-permissions','--keep-old-files','--directory',str(root),'--file',str(tar)],R);assert all(digest(root/n)==v for n,v in hashes.items());put(g/'engine-sha.json',hashes);patch=(root/y).read_bytes();assert patch.count(b'    - id: zichuan-suite\n      name: /'+entry.encode()+b'\n')==1 and not b'name: zichuan-suite\n' in patch;assert hashes[entry]==digest(repo/'dsh-suite/lib/index.js') and (root/entry).stat().st_size>0;put(g/'dsh-web.patch.yml',patch)
  v={'checked':now(),'archive':str(arch),'archiveSha':meta['rootfsSha256'],'tarSha':meta['tarSha256'],'entries':len(names),'engineDigests':len(hashes),'entry':'/'+entry,'entrySize':(root/entry).stat().st_size,'entrySha':hashes[entry],'patchSha':hashes[y],'versions':[meta['nodeVersion'],meta['dshVersion']]};put(g/'identity.json',v);print(v)
