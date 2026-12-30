from build import *
import copy
D=E/'09-freeze';allow={'runtime/lib/rtbuild.py','runtime/patches/pins.json','runtime/patches/series','runtime/patches/profile-lifetime.diff','runtime/patches/suite-identity.diff','runtime/tests/profile-disposals.mjs','runtime/tests/run-suite-profile.py','runtime/tests/suite-profile.mjs'}
def read(p):return json.loads(p.read_bytes())
def cmd(*args):return git(repo,*args)
def tree(ref):
 data={}
 for line in cmd('ls-tree','-r','-z',ref).split(b'\0'):
  if line:
   rec,k=line.split(b'\t',1);data[k.decode()]=rec.decode()
 return data
def compare(a,b):return sorted(k for k in a.keys()|b.keys() if a.get(k)!=b.get(k))
def diff(first,last,label):
 changes=cmd('diff','--name-status',first,last);put(D/(label+'.paths'),changes);cmd('diff','--check',first,last);put(D/(label+'.stat'),cmd('diff','--stat',first,last));raw=cmd('diff','--full-index','--binary',first,last);put(D/(label+'.diff'),raw);return sha(raw)
def audit():
 assert not D.exists();assert cmd('log','-1','--format=%H %P').decode().strip()==L+' '+H and cmd('branch','--show-current').decode().strip()==br
 assert not cmd('diff','--cached','--name-only');assert set(x[3:] for x in cmd('status','--porcelain').decode().splitlines())==allow
 assert not read(E/'08-matrix-audit/summary.json')['failed'] and (E/'08-end').read_text().split()[-1]=='0'
 chain=read(E/'07-chain/chain.json');changes=read(E/'07-chain/engine-changes.json');meta='etc/dsh-app/runtime.json'
 assert set(chain)=={'opt/dsh/node_modules/@deepseek-ai/'+k for k in ['cordis-plugin-loader/lib/index.js','dsh/lib/profile-boot-e2mS45fC.js']}
 assert set(changes)==set(chain)|{meta}==set(read(E/'07-tar-comparison.json')['changes'])
 assert changes[meta]['new']==read(E/'07-metadata/verified.json')['new']==digest(root/meta)
 assert snapshot()==read(g/'source.json')==read(g/'after.json');assert digest(repo/lock)=='9809a7a64fd5d40df441a30fb4407c037802162d75e8a8e39dc0ef2569bec2ab'
 for line in (E/'08-driver.sha256').read_text().splitlines():
  s,k=line.split();assert digest(repo/k)==s
 pd=repo/'runtime/patches';p=read(pd/'pins.json');q=json.loads(cmd('show',L+':runtime/patches/pins.json'));v='0.2.2-rc.1';new=['suite-identity.diff','profile-lifetime.diff'];assert p['profileBuild']['patches']=={k:digest(pd/k) for k in new}
 assert p['profileBuild']['suite']==dict(name='zichuan-suite',root='/opt/dsh/node_modules/zichuan-suite',version='1.0.0')
 assert p['targetSets']['android']==q['targetSets']['android']+new
 for target in ('android','ohos'):
  assert [k for k in p['targetSets'][target] if k not in new]==q['targetSets'][target]
 assert p['targetSets']['ohos'][:len(p['targetSets']['android'])]==p['targetSets']['android']
 assert (pd/'series').read_bytes().replace(('\n'.join(new)+'\n').encode(),b'')==cmd('show',L+':runtime/patches/series')
 ohos='zzzzzzzzzzzzzz-ohos-plugin-packages.diff';profile='node_modules/@deepseek-ai/dsh/lib/profile-boot-e2mS45fC.js'
 old=q['patches'][ohos][v][profile];current=p['patches'][ohos][v][profile];assert old['before']==p['patches'][new[1]][v][profile]['before'] and current['before']==p['patches'][new[1]][v][profile]['after']
 only=copy.deepcopy(p);only.pop('profileBuild');only['targetSets']=q['targetSets'];only['patches'][ohos][v][profile]=old
 for key in new:only['patches'].pop(key)
 assert only==q
 assert sha(git(A,'diff','--abbrev=7'))=='14facd550a0970dc666a6f45493d082395b9fd60696d41b74e4c527362148eef'
 print('pre-stage source, patch set, driver and freeze checks complete',flush=True)
 cmd('add','--',*sorted(allow));assert not cmd('diff','--name-only');assert set(cmd('diff','--cached','--name-only').decode().splitlines())==allow
 cmd('diff','--cached','--check');target=cmd('write-tree').decode().strip();prior=tree(L);base=tree(H);candidate=tree(target);local=compare(prior,candidate);remote=compare(base,candidate);assert local==sorted(allow) and remote==sorted(allow|{'runtime/tests/test_runtime_layers.py'})
 assert compare(base,prior)==sorted({'runtime/lib/rtbuild.py','runtime/tests/test_runtime_layers.py','runtime/tests/run-suite-profile.py','runtime/tests/suite-profile.mjs'})
 for k in local:
  assert cmd('show',target+':'+k)==(repo/k).read_bytes();put(D/'candidate'/k,(repo/k).read_bytes())
 put(D/'pre-commit.status',cmd('status','--porcelain'));put(D/'tree.entries',cmd('ls-tree','-r',target));put(D/'base.entries',cmd('ls-tree','-r',H));put(D/'parent.entries',cmd('ls-tree','-r',L))
 data=dict(checked=now(),branch=br,remote=H,parent=L,tree=target,total=dict(base=len(base),parent=len(prior),staged=len(candidate)),unchangedVsParent=len(prior.keys()&candidate.keys()-set(local)),unchangedVsRemote=len(base.keys()&candidate.keys()-set(remote)),fromParent=local,fromRemote=remote,sha256={k:digest(repo/k) for k in local},patches={k:len(v) for k,v in p['targetSets'].items()},ohosBefore=old,ohosAfter=current,lock=digest(repo/lock),fromParentSHA=diff(L,target,'local'),fromRemoteSHA=diff(H,target,'cumulative'),fromRemoteToParentSHA=diff(H,L,'previous'));put(D/'audit.json',data);print(data)
if __name__=='__main__':audit()
