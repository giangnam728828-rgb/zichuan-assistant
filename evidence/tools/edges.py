#!/usr/bin/env python3
"""Capture real closures once per case via main + node_tests. No full Gates init or real workload.
Invoke unmodified class functions with original callbacks. Trace traps fire before callback bodies.
Run isolated with -I -B. Output root must be new. No network or external inputs."""
import sys,os,hashlib,json,shutil,importlib.util,subprocess,contextlib,csv,datetime,inspect
from pathlib import Path
from unittest.mock import patch
assert __debug__
C=Path(sys.argv[1]).resolve(); O=Path(sys.argv[2]).resolve(); assert not O.is_relative_to(C);O.mkdir(parents=True,exist_ok=False)
source=C/'tooling/ohos/run-gates.py'; H=hashlib.sha256(source.read_bytes()).hexdigest();assert H=='dd3e78db3372582cc3244e8e54f05cf755d929b063059cbf44564e35e91a1320'
spec=importlib.util.spec_from_file_location('candidate_gates',source); m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m); G=m.Gates
realrun=G.run; realinternal=G.internal
assert m.REPOSITORY==C and realrun.__code__.co_firstlineno==284 and realinternal.__code__.co_firstlineno==389
names=['output-utf8']+['grep-description-'+s for s in ('jit','strict','android-old-env','linux-old-env','openharmony-no-marker')]+['rg-inputs']
producers=['android-targets','prepared-inputs','rg-inputs']; coverage=json.loads((C/'tooling/ohos/gate-coverage.json').read_text()); node=Path(shutil.which('node')); cxx=Path(shutil.which('c++'));assert node.is_file() and cxx.is_file()
def save(p,x):p.write_text(json.dumps(x,ensure_ascii=False,indent=2,default=str)+'\n')
class StopRegistration(Exception):pass
class InjectedFailure(Exception):pass
class Capture(G):
 def __init__(self,args):
  self.args=args; self.source=C; self.flutter_source=C; self.out=args.out;self.config={};self.paths={'node_root':node.parent.parent,'cxx':cxx};self.coverage=coverage;self.base_env={'PATH':os.defpath,'LANG':'C.UTF-8','LC_ALL':'C.UTF-8','TZ':'UTC','PYTHONDONTWRITEBYTECODE':'1'};self.flutter_env={};self.rows=[];self.results={};self.plan=[];self.covered=set();self.calls={}; self.out.mkdir(exist_ok=False)
 def record(self,name,kind,cb,kw):
  if name in names+producers:
   assert name not in self.calls and callable(cb)
   stack=[];frame=sys._getframe(2)
   while frame and frame.f_code.co_filename==str(source):stack.append([frame.f_code.co_name,frame.f_lineno]);frame=frame.f_back
   self.calls[name]=(kind,cb,kw,stack)
   if set(self.calls)==set(names+producers):raise StopRegistration(self)
 def run(self,name,argv,**kw):self.record(name,'run',argv,kw)
 def internal(self,name,action,**kw):self.record(name,'internal',action,kw)

def capture(out):
 with patch.object(m,'Gates',Capture),patch.object(sys,'argv',[str(source),'--config',str(C/'tooling/ohos/gate-inputs.example.json'),'--out',str(out)]):
  try:m.main()
  except StopRegistration as ex:g=ex.args[0]
  else:raise AssertionError('required registrations not reached')
 assert m.Gates is G and G.run is realrun and G.internal is realinternal and Capture.node_tests is G.node_tests
 return g

def details(t):
 kind,cb,kw,stack=t;return {'method':'Gates.'+kind,'callback':cb.__qualname__,'callbackLine':cb.__code__.co_firstlineno,'registrationStack':stack,'needs':list(kw.get('needs',())),'tests':kw.get('tests',[]),'timeout':kw.get('timeout')}
# Out-of-band preview only. Never evaluated on a blocked invocation.
preview=capture(O/'preview-only'); desc={}
for name in names:
 t=preview.calls[name];kind,cb,kw,_=t; want=['android-targets','rg-inputs' if name.startswith('grep-') else 'prepared-inputs']; d=details(t);assert d['needs']==want
 d['argvPreviewSeparateRegistration']=list(map(str,cb())) if kind=='run' else None
 if name.startswith('grep-'):
  extra=inspect.getclosurevars(kw['env']).nonlocals['extra']();assert extra['M6_DESCRIPTION_MODE']==name.removeprefix('grep-description-');d['modeInputsPreview']=extra
 if name=='rg-inputs':
  rel='node_modules/@deepseek-ai/dsh-tool-fs-search/lib/index.js';pins=json.loads((C/'runtime/patches/pins.json').read_text());chain=pins['targetSets']['ohos'];first='zzzzzzzzzzz-ohos-search-ignore-description.diff';d['internalCommandTemplatesNotExecuted']=[]
  for p in reversed(chain[chain.index(first):]):
   pin=pins['patches'][p].get('0.2.2-rc.1',{}).get(rel)
   if pin:
    for flag in (['--check'],[]):d['internalCommandTemplatesNotExecuted'].append({'pin':pin,'argv':['git','apply','--reverse','--include='+rel,*flag,str(C/'runtime/patches'/p)]})
  assert d['internalCommandTemplatesNotExecuted']
 desc[name]=d
save(O/'registrations.json',dict(runnerSha256=H,source=C,registration='main() up to last requested consumer; recording subclass, original node_tests; no config, producer artifacts or normal initialization. Separate preview is not a child command.',consumers=desc,producerRegistrations={k:details(preview.calls[k]) for k in producers}))
class AuditResults(dict):
 def __init__(self,initial):super().__init__(initial);self.reads=[]
 def get(self,key,*default):
  result=super().get(key,*default);self.reads.append({'name':key,'present':key in self,'value':result});return result

def injected_action(_):raise InjectedFailure('controlled producer failure, no production action')

def exercise(name,dep,mode):
 loc=O/name/dep/mode;loc.mkdir(parents=True);g=capture(loc/'gate'); t=g.calls[name];kind,cb,kw,stack=t;needs=list(kw['needs']);assert details(t)=={k:v for k,v in desc[name].items() if k in details(t)}
 companion=next(k for k in needs if k!=dep);g.results[companion]='PASS' # only the other edge is seeded, no real producer success claim
 pkind=g.calls[dep][0]; injected=None
 if mode=='FAIL':
  if pkind=='run':
   injected=[sys.executable,'-I','-B','-c','import sys; print("controlled producer exit 7",file=sys.stderr); sys.exit(7)'];realrun(g,dep,injected,scope='controlled producer injection; NOT real producer payload');assert g.rows[-1]['exitCode']==7
  else:
   injected='injected_action raises InjectedFailure';realinternal(g,dep,injected_action,scope='controlled producer injection; NOT real producer payload');assert 'InjectedFailure' in g.rows[-1]['error']
  assert g.results[dep]=='FAIL' and g.rows[-1]['status']=='FAIL'
 else:assert dep not in g.results and not (g.out/'groups'/dep).exists() and not g.rows
 initial=dict(g.results);g.results=AuditResults(initial); trap={'argv':0,'env':0,'Popen':0,'action':0,'cwd':0};lines=[];codes={cb.__code__:'argv' if kind=='run' else 'action'}
 for key in ['env','cwd']:
  if callable(kw.get(key)):codes[kw[key].__code__]=key
 def hit(label):
  trap[label]+=1;(loc/('TRIPPED-'+label)).touch();raise AssertionError('consumer sentinel '+label)
 def trace(frame,event,arg):
  if event=='call' and frame.f_code in codes:hit(codes[frame.f_code])
  if event=='line' and frame.f_code in (realrun.__code__,realinternal.__code__):lines.append(frame.f_lineno)
  return trace
 assert sys.gettrace() is None
 with patch.object(subprocess,'Popen',side_effect=lambda *a,**k:hit('Popen')) as popen:
  try:
   sys.settrace(trace);ret=(realrun if kind=='run' else realinternal)(g,name,cb,**kw)
  finally:sys.settrace(None)
  assert popen.call_count==0
 directory=g.out/'groups'/name;row=json.loads((directory/'result.json').read_text());assert row==g.rows[-1]==json.loads((g.out/'progress.json').read_text())[-1]
 assert g.results[name]==row['status']=='BLOCKED_NOT_RUN' and row['dependencies']==needs
 assert row['reason']=='prerequisite groups did not pass: '+dep and row.get('exitCode') is None and 'pid' not in row and 'argv' not in row and 'details' not in row
 assert ret is (False if kind=='run' else None); assert set(p.name for p in directory.iterdir())=={'result.json'}
 assert [x['name'] for x in g.results.reads]==needs and all(v==0 for v in trap.values())
 assert (300 if kind=='run' else 396) in lines and not set(lines)&({303,304,305,319} if kind=='run' else {397})
 result={'identity':name,'runnerSha256':H,'registration':details(t),'isolatedProducer':dep,'producerMode':mode,'injectedPayload':injected,'producerRecord':g.rows[0] if mode=='FAIL' else None,'initialResultMap':initial,'companionSeedOnly':companion,'actualDependencyReads':g.results.reads,'lineTrace':lines,'sentinelHits':trap,'consumer':row,'consumerExecutedArgv':None,'consumerExit':None,'argvPreviewSeparateRegistration':desc[name]['argvPreviewSeparateRegistration'],'verdict':'BLOCKED_NOT_RUN','assertionsSatisfied':True}
 save(loc/'audit.json',result);print(json.dumps({'consumer':name,'case':mode,'dep':dep,'trap':trap,'reason':row['reason']},ensure_ascii=False));return [name,kind,';'.join(needs),dep,mode,companion,row['status'],sum(trap.values()),str((loc/'audit.json').relative_to(O))]
start=m.utc();rows=[]
for name in names:
 for dep in desc[name]['needs']:
  for mode in ['FAIL','MISSING']:
   loc=O/name/dep;loc.mkdir(exist_ok=True,parents=True)
   with (loc/(mode+'.stdout.log')).open('x') as stdout,(loc/(mode+'.stderr.log')).open('x') as stderr,contextlib.redirect_stdout(stdout),contextlib.redirect_stderr(stderr):rows.append(exercise(name,dep,mode))
   print(*rows[-1][0:8],flush=True)
assert len(rows)==len({(r[0],r[3],r[4]) for r in rows})==28
with (O/'matrix.csv').open('x') as f:
 w=csv.writer(f);w.writerow(['consumer','method','needs','injectedProducer','injection','companionSeedOnly','consumerStatus','totalSentinelHits','evidence']);w.writerows(rows)
save(O/'summary.json',{'startedUTC':start,'endedUTC':m.utc(),'consumers':len(names),'edges':len(rows)//2,'cases':len(rows),'BLOCKED_NOT_RUN':sum(r[6]=='BLOCKED_NOT_RUN' for r in rows),'consumerSentinelHits':sum(r[7] for r in rows),'runCases':sum(r[1]=='run' for r in rows),'internalCases':sum(r[1]=='internal' for r in rows),'productionPayloadRuns':0,'scope':'LOCAL_CONTROLLED_INJECTION; only dependency guards tested. Not a cloud or workload pass.'})
