from pathlib import Path as P
import subprocess as sp, hashlib, zipfile, json, urllib.request as url, datetime as dt, os, sys
R=P(__file__).resolve().parent; E=R/'evidence'; E.mkdir(exist_ok=True); A=P('<LOCAL_WORKSPACE>/zichuan-assistant-audit'); repo=R/'repo'
h='f567728ac489115953ed7f110d2c3c39caaea68f'; b='cc8ffdb4590871360a15ef2fcd072ff8103840cc'; br='ai/phase0-pr4a-dsh-suite-security'; name='giangnam728828-rgb/zichuan-assistant'; target=['runtime/lib/rtbuild.py','runtime/tests/test_runtime_layers.py']; lock='runtime/locks/ubuntu-noble-amd64.json'
def sha(x):return hashlib.sha256(x).hexdigest()
def put(p,x):
 p.parent.mkdir(exist_ok=True,parents=True)
 with p.open('xb') as f:f.write(x if isinstance(x,bytes) else (json.dumps(x,indent=2,ensure_ascii=False)+'\n').encode())
def now():return dt.datetime.now().astimezone().isoformat()
def run(key,args,cwd=A,env=None,ok=(0,)):
 d=E/key;d.mkdir(parents=True);rec=dict(cmd=args,cwd=str(cwd),start=now(),env=env);print(key,args,flush=True)
 with (d/'stdout').open('xb') as out,(d/'stderr').open('xb') as err:r=sp.run(args,cwd=cwd,env=env,stdout=out,stderr=err)
 put(d/'result.json',dict(rec,exit=r.returncode,end=now()));print('exit',r.returncode,flush=True);assert r.returncode in ok,key;return (d/'stdout').read_bytes()
def audit(label):
 d=label+'/';status=run(d+'status',['git','--no-optional-locks','status','--porcelain=v2','--branch']);print(status.decode()); assert h.encode() in status
 run(d+'check',['git','diff','--check']);run(d+'refs',['git','branch','-avv']);run(d+'scope',['git','diff','--stat']);f=run(d+'all',['git','diff','--binary','--full-index']);s=run(d+'t1',['git','diff','--binary','--full-index','--',*target]);files={}
 for p in target+[lock,'runtime/locks/dsh-0.2.2-rc.1/package-lock.json','dsh-suite/package.json']:
  before=sp.check_output(['git','show',h+':'+p],cwd=A);files[p]=dict(head=sha(before),local=sha((A/p).read_bytes()))
 meta=dict(full_diff=sha(f),T1_diff=sha(s),files=files);put(E/d/'state.json',meta);print(meta);return meta
if __name__=='__main__':
 if sys.argv[1]=='audit':
  m=audit('00-original');z=P('<LOCAL_ORIGINAL_ZIP>');assert sha(z.read_bytes())=='9fee521dd2b11c68a5975080f6bf5da28728c790e462173fdc38ea1efbf8c4c6'
  with zipfile.ZipFile(z) as a:
   assert a.testzip() is None; hashes={k:sha(a.read(k)) for k in a.namelist()};print(hashes);put(E/'00-original/zip.json',dict(path=str(z),sha=sha(z.read_bytes()),members=hashes));k,=[key for key,v in hashes.items() if v=='3e2a1cb3defa83c8c59e5dc1a030f0db75159e2b643532c581721de3fcb3835b'];put(E/'00-original/T1.diff',a.read(k));
   for p in target:
    k,=[x for x in hashes if x.endswith('/source/'+p) or x=='source/'+p];print('source',p,hashes[k],m['files'][p]['local']);put(E/'00-original/source'/p,a.read(k))
 if sys.argv[1]=='remote':
  key=sys.argv[2]; d=E/key;tip=run(key+'/branches',['git','-c','credential.helper=','ls-remote','https://github.com/'+name+'.git',*[f'refs/heads/{x}' for x in [br,'feat/pet-integration-prep','ai/phase0-pr5-complete-ci-gates']],'refs/pull/4/head','refs/pull/5/head'],R,dict(PATH='/usr/bin:/bin',HOME=str(R),GIT_TERMINAL_PROMPT='0'));print(tip.decode());refs={x.split()[1]:x.split()[0] for x in tip.decode().splitlines()};assert refs['refs/heads/'+br]==refs['refs/pull/4/head']==h and refs['refs/heads/feat/pet-integration-prep']==b
  def get(route):
   u='https://api.github.com/repos/'+name+'/'+route;print(u,flush=True)
   with url.urlopen(url.Request(u,headers={'User-Agent':'pr4b-baseline-check'}),timeout=25) as v:return json.load(v)
  for n in (4,5):
   x=get('pulls/'+str(n));v={k:x[k] for k in ['number','state','draft','merged','changed_files','html_url']};v['checked']=now()
   for k in ['head','base']:v[k]=[x[k]['repo']['full_name'],x[k]['ref'],x[k]['sha']]
   print(v,flush=True);put(d/f'pr{n}.json',v);assert v['state']=='open' and v['draft'] and not v['merged'] and v['head'][0]==v['base'][0]==name and v['head'][2]==refs['refs/heads/'+v['head'][1]]==refs[f'refs/pull/{n}/head'] and v['base'][2]==refs['refs/heads/'+v['base'][1]]
   if n==4:assert v['head'][1:]==[br,h] and v['base'][1:]==['feat/pet-integration-prep',b]
   else:assert v['base'][1:]==[br,h]
   paths=[{k:y[k] for k in ['filename','status','sha']} for y in get(f'pulls/{n}/files?per_page=100')];assert len(paths)==v['changed_files'];put(d/f'files{n}.json',paths)
