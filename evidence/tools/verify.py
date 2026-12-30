#!/usr/bin/env python3
"""Offline reviewer: run with Python 3 in any directory after extracting the archive. No network, no writes."""
import json,csv,hashlib,sys
from pathlib import Path
assert __debug__, 'Do not run with -O'
P=Path(__file__).resolve().parents[1]
def load(rel):return json.loads((P/rel).read_text())
def rows(rel):
 with (P/rel).open(encoding='utf-8-sig') as f:return list(csv.DictReader(f))
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
manifest=P/'SHA256SUMS.txt'; hashes={}
for line in manifest.read_text().splitlines():
 h,rel=line.split('  ',1);p=P/rel;assert not p.is_symlink() and p.resolve().is_relative_to(P) and rel not in hashes;assert sha(p)==h,rel;hashes[rel]=h
assert {x.relative_to(P).as_posix() for x in P.rglob('*') if x.is_file() and x!=manifest}==set(hashes)
pre,post=(load('baseline/'+n+'.json') for n in ['before','after']);assert pre['sealed']==post['sealed'] and pre['manifestSHA256']==post['manifestSHA256']==sha(P/'baseline/candidate.sha256')
tracked={line.split('  ',1)[1]:line.split('  ',1)[0] for line in (P/'baseline/candidate.sha256').read_text().splitlines()};assert len(tracked)==8889
for r,h in hashes.items():
 if r.startswith('reference/candidate/'):assert tracked[r[len('reference/candidate/'):]]==h
assert sha(P/'reference/fix001.full-index.diff')==pre['sealed']['fullIndexDiffSHA256']
assert sha(P/'cloud/original-workflow.txt')==tracked['.github/workflows/phase0-pr5-complete-ci-gates.yml']
mat=rows('chains/live/matrix.csv');assert len(mat)==28; cases=set();regs=load('chains/live/registrations.json')['consumers'];assert len(regs)==7
for item in mat:
 n,p,m=item['consumer'],item['injectedProducer'],item['injection'];d=Path('chains/live')/item['evidence'];v=load(d);saved=load(d.parent/'gate/groups'/n/'result.json');assert saved==v['consumer'] and saved==load(d.parent/'gate/progress.json')[-1]
 assert saved['status']==item['consumerStatus']=='BLOCKED_NOT_RUN' and saved['reason']=='prerequisite groups did not pass: '+p and saved['dependencies']==regs[n]['needs']
 assert v['identity']==n and v['isolatedProducer']==p and v['producerMode']==m and p in saved['dependencies'];assert v['runnerSha256']==tracked['tooling/ohos/run-gates.py']
 assert v['assertionsSatisfied'] and all(x==0 for x in v['sentinelHits'].values()) and not any(k in saved for k in ['pid','argv','details'])
 assert v['consumerExit'] is None and v['consumerExecutedArgv'] is None and saved.get('exitCode') is None
 assert (396 if n=='rg-inputs' else 300) in v['lineTrace'] and not set(v['lineTrace'])&{303,304,305,319,397}
 assert [x['name'] for x in v['actualDependencyReads']]==regs[n]['needs']
 assert v['initialResultMap'][v['companionSeedOnly']]=='PASS' and len(v['initialResultMap'])==(2 if m=='FAIL' else 1)
 if m=='FAIL':
  assert v['producerRecord']==load(d.parent/'gate/groups'/p/'result.json') and v['producerRecord']['status']=='FAIL'
  if p=='android-targets':assert v['producerRecord']['exitCode']==7
  else:assert 'InjectedFailure' in v['producerRecord']['error']
 else:assert m=='MISSING' and p not in v['initialResultMap'] and v['producerRecord'] is None
 cases.add((n,p,m))
assert cases=={(n,p,m) for n,g in regs.items() for p in g['needs'] for m in ['FAIL','MISSING']} and len(cases)==28
assert (P/'chains/live.exit').read_text().strip()=='0'; run=rows('runtime/inventory-static.csv');assert len(run)==434 and all(r['status']=='CLOUD_NOT_RUN' and not r['exit'] and not r['processSample'] and r['sha256']==tracked[r['file']] for r in run);assert sum(r['historicWatch']=='WATCH' for r in run)==2
patches=rows('runtime/android-patch-order.csv');assert len(patches)==154 and all(r['application']=='CLOUD_NOT_RUN' and r['sha256']==tracked['runtime/patches/'+r['name']] for r in patches)
f=load('flutter/pair.json');assert f['planEqual'] and f['pairedTestIds']==0 and len(f['shards'])==8 and all(s['cloudStatus']=='CLOUD_NOT_RUN' and s['exit'] is None for s in f['shards']);assert sha(P/'flutter/Base/members.json')==sha(P/'flutter/Head/members.json')
g=load('guest/scope.json');assert len(g['checks'])==24 and g['preflight']['exit'] is None and all(x['status']=='CLOUD_NOT_RUN' for x in g['checks'])
i=load('inputs/readiness.json');assert len(i['inputs'])==8 and sum(x['inSeven'] for x in i['inputs'])==7 and sum(x['material']=='ORIGINAL_BYTES_VERIFIED' for x in i['inputs'])==5 and not any(x['configuredReady'] for x in i['inputs'])
print('Offline archive verification:',len(hashes),'payload hashes; 28 controlled BLOCKED_NOT_RUN; 434/8/24 cloud records NOT RUN; no gate pass inferred.')
