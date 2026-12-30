from gate import *
import runpy,collections
m=runpy.run_path(str(repo/'runtime/tests/run-suite-profile.py'))
key=sys.argv[1]; base=E/key;dest=E/(key+'-audit');dest.mkdir()
def read(p):return json.loads(p.read_bytes())
rows=read(base/'matrix.json');assert [x['case'] for x in rows]==list(m['CASES']) and len(rows)==24
manifest=read(E/'06-build/identity.json');entry=manifest['entry'];allrows={};fail=[];total=0
for case in ('dump','cli',*m['CASES']):
 d=base/case;r=read(d/'command.json');assert r['mode']==case and r['reaped'] and r['group_gone'] and not r['timeout'];assert 'NODE_PATH' not in r['env'] and 'NODE_OPTIONS' not in r['env']
 for f in ['stdout','stderr']:assert digest(d/f)==r['streams'][f]['sha256']
 err=(d/'stderr').read_text();out=(d/'stdout').read_text();forced=any(x in err for x in ['forceExitOnce','shutdown watchdog expired','WARNING: Exited the environment'])
 s={'exit':r['exit'],'elapsed':round(r['end']-r['start'],3),'forced':forced};allrows[case]=s
 if case in ('dump','cli'):
  assert r['exit']==0 and (r['cli_sigterm'] if case=='cli' else 'name: file://'+entry in out) and not forced;continue
 assert r['driver']==digest(m['DRIVER']) and r['observer']==digest(m['HERE']/'profile-disposals.mjs')
 a=read(d/'assessment.json');assert a==next(x for x in rows if x['case']==case) and a['exit']==r['exit']
 life=[json.loads(line) for line in (d/'disposals.jsonl').read_text().splitlines()];tr=[json.loads(line[6:]) for line in out.splitlines() if line.startswith('TRACE ')]
 ids={x['id'] for x in life if x['kind']=='begin'};done=[x['id'] for x in life if x['kind']=='end'];stages=[x for x in life if x['kind']=='release'];starts=[x['ms'] for x in stages if x['phase']=='start' and x['name']=='reload'];ends=[x['ms'] for x in stages if x['phase']=='end' and x['name']=='failLoud'];durations=[round(e-b,3) for b,e in zip(starts,ends)]
 c=collections.Counter(t['type'] for t in tr);facts={'active':a['counts'],'assertions':len(a['checks']),'failed':a['failed'],'beforeExit':c['beforeExit'],'start':c['start'],'bootRejected':c['boot.rejected'],'disposals':[len(ids),len(done)],'errors':[t.get('code') or t.get('message','')[:100] for t in tr if t['type'] in ('boot.rejected','shutdown.rejected','fiber.rejected')],'shutdownMs':durations,'rootMs':[round(x['duration'],3) for x in stages if x['name']=='root' and x['phase']=='end'],'disposalErrors':sum('failure' in x for x in life if x['kind']=='end'),'listenerDelta':a['listener_delta']};s.update(facts);total+=len(ids)
 if a['failed'] or forced or not (ids==set(done) and len(ids)==len(done)==a['disposers']==a['completed'] and len(starts)==len(ends) and c['beforeExit']==1 and not c['earlyExit']):fail.append(case)
 if case in ('pair','positive','overlap'):
  assert c['start']==2 and len(set(t['pid'] for t in tr if t['type']=='start'))==1
 if case in ('wrong-name','wrong-version'):
  what=case.split('-')[1];assert not (c['EntryTree.import'] or c['apply'] or c['registry.plugin']) and any(t['type']=='boot.rejected' and 'package '+what+' mismatch' in t['message'] for t in tr)
print('analysis',len(rows),'cases,',total,'calls, failed',fail);print('pair',allrows['pair']);put(dest/'summary.json',dict(checked=now(),matrix=digest(base/'matrix.json'),disposers=total,checks=sum(len(a['checks']) for a in rows),failed=fail,results=allrows));assert not fail
