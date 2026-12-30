from pathlib import Path as P
import os, re, json, hashlib, base64, tarfile, subprocess as sp, datetime, urllib.request as url, sys
R=P(__file__).resolve().parent; O=P('<PREVIOUS_ROOT>'); A=P('<WORKSPACE>/zichuan-assistant-audit'); E=R/'evidence'; repo=R/'repo'
H='f567728ac489115953ed7f110d2c3c39caaea68f'; B='cc8ffdb4590871360a15ef2fcd072ff8103840cc'; L='d76a9b208ee73aed692d04dfa9ecd05d3310f2a5'; br='ai/phase0-pr4a-dsh-suite-security'; lock='runtime/locks/dsh-0.2.2-rc.1/package-lock.json'; a='https://github.com/giangnam728828-rgb/zichuan-assistant'
def now():return datetime.datetime.now().astimezone().isoformat()
def sha(b):return hashlib.sha256(b).hexdigest()
def digest(p):
 with p.open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest()
def put(p,x):
 p.parent.mkdir(exist_ok=True,parents=True)
 with p.open('xb') as f:f.write(x if isinstance(x,bytes) else (json.dumps(x,indent=2,ensure_ascii=False)+'\n').encode())
def git(path,*args):return sp.check_output(['git','--no-optional-locks',*args],cwd=path)
def check(d,first=False):
 if not first:put(d/'refs',git(R,'-c','credential.helper=','ls-remote',a+'.git','refs/heads/*','refs/pull/4/head','refs/pull/5/head'))
 refs={r:s for s,r in map(str.split,(d/'refs').read_text().splitlines())}; ev=refs['refs/heads/evidence/za-p0-pr4b-implement-001-continue-review'];assert ev=='112a3b3d6e4171e278e23cb8be199920a5c6e614'
 for n in [4,5]:
  u=f'{a}/pull/{n}'
  if first:raw=(R/f'web{n}.html').read_bytes()
  else:
   with url.urlopen(url.Request(u,headers={'User-Agent':'Mozilla/5.0','Cache-Control':'no-cache'}),timeout=30) as f:raw=f.read()
  def pull(x):
   if isinstance(x,dict):
    if 'headSha' in x:yield x
    for y in x.values():yield from pull(y)
  obj,=[v for script in re.findall(r'<script[^>]*application/json[^>]*>(.*?)</script>',raw.decode(),re.S) if '"headSha"' in script for v in pull(json.loads(script))];r={k:obj[k] for k in 'headBranch baseBranch headSha baseSha number state mergedTime closedTime mergeCommitSha headRepositoryName headRepositoryOwnerLogin'.split()};r.update(source=u,extracted=now(),htmlSha256=sha(raw));print(r);put(d/f'pr{n}.json',r);assert r['number']==n and r['state']=='DRAFT' and not any(r[k] for k in ['mergedTime','closedTime','mergeCommitSha']) and r['headSha']==refs['refs/heads/'+r['headBranch']]==refs[f'refs/pull/{n}/head'] and r['baseSha']==refs['refs/heads/'+r['baseBranch']];assert (r['baseSha'],r['headSha'],r['headBranch'])==(B,H,br) if n==4 else r['baseSha']==H
 shared=git(A,'diff','--abbrev=7');prev=O/'repo';v=dict(checked=now(),shared=git(A,'status','--short','--branch').decode(),sharedSHA=sha(shared),previous=git(prev,'status','--short','--branch').decode(),parent=git(prev,'log','-1','--format=%H %P').decode().strip(),diff=sha(git(prev,'diff','--binary','--full-index','HEAD^','HEAD')),evidence=ev,node=sp.check_output(['node','-v']).decode().strip());print(v);put(d/'local.json',v);assert v['sharedSHA']=='14facd550a0970dc666a6f45493d082395b9fd60696d41b74e4c527362148eef' and v['parent']==L+' '+H and v['diff']=='27febcb835e32d8f87edbbba182b9f1519baf1f84641a52d1b6e3db583969c7f' and v['node']=='v24.22.1' and v['previous'].strip()=='## '+br
 if not first:return
 f=prev/lock;assert digest(f)=='9809a7a64fd5d40df441a30fb4407c037802162d75e8a8e39dc0ef2569bec2ab';pk=json.loads(f.read_bytes())['packages'];old=O/'evidence';eng=json.loads((old/'03-build/engine-sha.json').read_bytes());pub=P('<EARLIER_REVIEW_ROOT>/publish/evidence/ZA-P0-PR4B-IMPLEMENT-001-CONTINUE');meta=json.loads((old/'09-source/packages.json').read_bytes());src={}
 for p in sorted((old/'09-source/installed').rglob('*.js')):
  rel=p.relative_to(old/'09-source/installed');pkg=rel.parts[0];name='node_modules/@deepseek-ai/'+pkg;key='opt/dsh/'+name+'/'+str(P(*rel.parts[1:]));sri=pk[name]['integrity'];h=base64.b64decode(sri.split('-')[1]).hex();tgz=prev/'runtime/.cache/npm/_cacache/content-v2/sha512'/h[:2]/h[2:4]/h[4:];assert hashlib.sha512(tgz.read_bytes()).hexdigest()==h and sri==meta[pkg]['integrity'];assert digest(p)==digest(O/'rootfs'/key)==eng[key]==digest(pub/p.relative_to(old)),p
  with tarfile.open(tgz,'r:gz') as t:up=t.extractfile('package/'+str(P(*rel.parts[1:]))).read()
  put(d/'npm'/rel,up);put(d/'before'/rel,p.read_bytes());src[key]=dict(version=pk[name]['version'],tarball=pk[name]['resolved'],sri=sri,npm=sha(up),baseline=digest(p),priorEvidence=ev);print(key,sha(up),digest(p))
 put(d/'sources.json',src);put(d/'manifest.json',(old/'03-build/archive-manifest.json').read_bytes());assert digest(O/'rootfs.tar')=='6d38c57b0936e165b279c294fb7dda5528ab70129e58fb2009077f25f1975842';print('original tar verified')
if __name__=='__main__':check(E/sys.argv[1],sys.argv[1]=='00-gate')
