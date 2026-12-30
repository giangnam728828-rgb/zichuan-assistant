#!/usr/bin/env python3
"""Verify the read-only API object selections, direct edges, local Base compatibility and actual archive members. No extraction."""
from pathlib import Path
import json,tarfile,sys,hashlib,ast,importlib.util,csv,os,subprocess as sp,shutil
assert __debug__
W=Path.cwd();C=W/'candidate';S=Path('/root/za-fix001.UaqkS3J3');E=W/'evidence';I=E/'inputs';V=W/'verified-originals';H=S/'before';B=S/'base';D=E/'chains'
def dump(p,x):p.write_text(json.dumps(x,indent=2,ensure_ascii=False)+'\n')
def sha(data):return hashlib.sha256(data).hexdigest()
def hashfile(p):return sha(p.read_bytes())
def obj(data):return hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
def git(root,*args):return sp.check_output(['git','--no-optional-locks','-C',str(root),*args]).decode().strip()
def load(p):return json.loads(p.read_text())
remote={
'docs/design/harmonyos/evidence-20261102.md':'739bd553c137533fcf2f12a689c341c756dbe91a',
'tooling/ohos/GATES.zh.md':'c170cca7fd1510f65d45864d52566e7e77180fdb',
'tooling/ohos/prepare-node-fetch.mjs':'0baff4e4318b0929228a22225037ebd4a020a2f1',
'tooling/ohos/embedding-fixes/pasteboard-settlement.json':'e67dd41b73f735a159772621116c8e9e14dc5d7c',
'docs/design/harmonyos/native-media.md':'e6a8526b470a4656a45e68d31aee66385d019050',
'runtime/ohos/node/BUILD.md':'230a7a0c3e2620822c45520fde2ac3c70df0d036',
'tooling/ohos/research/tinyemu-poweroff/source-lock.json':'957b3ae1d9b1b1153dc7a5b62ce47634702ba07c',
'tooling/ohos/tests/guest-mounts.test.py':'48c5c57ceeaab2fa25ed7fe9a307fcfd11eca7aa',
'docs/design/harmonyos/O5-fetch-closure.md':'964954aa665ec715ec90ea099d6382fcefa8e2c8',
'docs/changelog.md':'188004df8e4c5c3a99d100d928da329a27c2cd8b',
'runtime/ohos/lifecycle/index.mjs':'b2f616ef40402030e2d1caa19060578e377f8c54'}
for f,h in remote.items():assert obj((C/f).read_bytes())==h and git(H,'rev-parse','HEAD:'+f)==h,f
historical=Path('/sdcard/Download/知川助手/ZA-P0-PR5-STAGE2-INDEPENDENT-VERIFY-003-RECOVERY-20261230/evidence');assert obj((historical/'inputs/readiness.json').read_bytes())=='72b93a0dd734ddff0c2043296b735817b988259d'
for f in ['inputs/readiness.json','ci/original-run-artifact-integrity.json']:
 p=historical/f; assert p.read_bytes()==(Path('/root/za-gh-evidence-upload.Du2s1I/work/evidence')/f).read_bytes();shutil.copyfile(p,E/'baseline'/('historical-003-'+p.name))
dump(I/'additional-api-objects.json',{'source':'Connector GraphQL Provenance / AdditionalReadOnly / SourceChecks, selected 2026-12-30 fields (not raw HTTP). All listed object IDs checked against file bytes.','headBlobs':remote,'003ReadinessBlob':obj((historical/'inputs/readiness.json').read_bytes()),'atHead':{'tooling/gate-inputs':None,'gate-inputs.json':None},'sample':'First 20 and last 5 of 66 project releases: no named Linux fetch_node original; no presumption about other assets or contents.'})
# Original catalog routine only, no call to main/patch-dsh.
module=importlib.util.spec_from_file_location('pinned_catalog',C/'runtime/tests/ohos/current-android-targets.py');a=importlib.util.module_from_spec(module);module.loader.exec_module(a)
res={}
for label,root in [('base',B),('head',H),('candidate',C)]:
 pins,names,inputs,identity,legacy=a.android_inputs(root);assert not legacy and len(names)==154
 res[label]=dict(androidIdentity=identity,number=len(names),locks={f:hashfile(root/'runtime/locks/dsh-0.2.2-rc.1'/f) for f in ['package.json','package-lock.json']},buildRecipeFile=hashfile(root/'runtime/build-runtime.sh'),patcher=hashfile(root/'runtime/lib/rtbuild.py'))
assert res['base']==res['head']==res['candidate'];assert git(B,'rev-parse','HEAD:runtime')==git(H,'rev-parse','HEAD:runtime')=='24909e22a9875f43bc2c6c7e0aca110aa19d67e7'
dump(I/'android-catalog.json',dict(scope='STATIC_VERIFIED. Fixed PR comparison Base is a compatible source candidate, not proof of designation as authoritative external baseline, pristine prefix or installed result.',source=str(B),explicitConfig=None,runtimeGitTreeBoth='24909e22a9875f43bc2c6c7e0aca110aa19d67e7',results=res))
# Verify all original files and in-archive identity without installing into the runner.
actual={p.name:dict(file=str(p),bytes=p.stat().st_size,sha256=hashfile(p)) for p in sorted(V.iterdir()) if p.is_file()};assert len(actual)==5
assert actual['530-lifecycle-index.mjs']['sha256']==load(I/'origins/route-530.json')['raw']['fileSHA256'];assert actual['PathProviderPlugin.ets']['sha256']==list(load(I/'origins/path-provider.json')['members'].values())[0]
for name,report in [('node-v24.22.1.tar.xz','node-archive'),('tinyemu-2019-12-21.tar.gz','tinyemu')]:assert actual[name]['sha256']==load(I/('origins/'+report+'.json'))['pin']
lock=load(C/'tooling/ohos/embedding-fixes/pasteboard-settlement.json');assert actual['flutter_embedding_release.har']['sha256']==lock['upstream']['harSha256']
with tarfile.open(V/'flutter_embedding_release.har') as t:
 harNames=t.getnames();members={name:sha(t.extractfile(name).read()) for name in lock['consumers']};assert members==lock['consumers'];dump(I/'har-consumers.json',members)
with tarfile.open(V/'node-v24.22.1.tar.xz',mode='r|xz') as t:
 members={};links=[]
 for e in t:
  name=e.name.partition('/')[2]
  if name.startswith('deps/undici/') or name in ('src/node_version.h','src/node_api.h','src/js_native_api.h'):
   if e.isfile():members[name]=sha(t.extractfile(e).read())
   elif not e.isdir():links.append(name)
assert members['deps/undici/src/lib/web/fetch/body.js']=='fd7e1fe68e263f3296ecf0f4f799b3099717ecd8c9626db9bab73b7a4db7eb7d' and members['deps/undici/src/lib/web/fetch/index.js']=='2cf8903bb2c17d83794edbd800adac4e8077cf9a21d315acf812d2f614e24bd6'
assert members['deps/undici/undici.js']=='50a6f643f00499ef75c5a36a0a610e7db4f5fbb0a2093ad4942b46fc797f7e26'
assert members['src/js_native_api.h']=='82d3708ce120f8000ec34d72e1aa70b0d7d8a43027986293681374a71b2cb840' and members['src/node_api.h']=='2d4560831e525b47b060ec8a0864ab73993df9e20215ce9f0fe7b24cd31af32a'
assert 'src/node_version.h' in members;dump(I/'node-members.json',dict(files=len(members),special=links,sha256=members));dump(I/'local-originals.json',actual)
example=C/'tooling/ohos/gate-inputs.example.json'; defs=load(example)['paths']; keys=['android_baseline','fetch_node','embedding_har','lifecycle_before_route','node_source','path_provider_source','tinyemu_source_archive','market_modules']
roots=[C,B,H,S/'fixed',W,Path('/root/za-b-recovery.sg722y'),Path('/root/za-b003.rwhZAzeW'),Path('/root/workspace'),Path('/root'),Path('/sdcard/Download/zichuan'),Path('/sdcard/Download/知川助手')]
check={str(r):[str(f) for f in [r/'gate-inputs.json',r/'tooling/ohos/gate-inputs.json',r/'tooling/gate-inputs',r/'gate-inputs',r/'market/package-lock.json',r/'market/node_modules',r/'node-with-fixed-builtin-fetch'] if f.exists()] for r in roots}
dump(I/'bounded-search.json',dict(scope='Exact relative locations per root: gate-inputs.json, tooling/ohos/gate-inputs.json, tooling/gate-inputs, gate-inputs, market/package-lock.json, market/node_modules and node-with-fixed-builtin-fetch. No implication about custom names, unknown directories or the cloud.',found=check,additionalGlobResults='No original gate config or requested named originals via targeted glob in current workspace, 知川助手 download directory, FIX, 003 and 003 recovery roots. Broader globs in /root and /root/workspace timed out and are not negative evidence.',exampleOnly={k:dict(relative=defs[k],resolvedIfExampleUsed=str((example.parent/defs[k]).resolve()),exists=(example.parent/defs[k]).exists()) for k in keys},candidateMarketDir=(C/'market').is_dir()))
# Verify all negative records a second time, independently of the injection script.
regs=load(D/'live/registrations.json')['consumers'];routes=[]
for consumer,r in regs.items():
 for producer in r['needs']:
  for injection in ['FAIL','MISSING']:
   path=D/'live'/consumer/producer/injection;data=load(path/'audit.json');saved=load(path/'gate/groups'/consumer/'result.json');assert data['consumer']==saved and saved['status']=='BLOCKED_NOT_RUN' and saved['reason'].split(': ')[1]==producer
   assert (producer in data['initialResultMap'])==(injection=='FAIL') and (path/'gate/groups'/producer/'result.json').exists()==(injection=='FAIL')
   assert all(v==0 for v in data['sentinelHits'].values()) and data['consumerExecutedArgv'] is None and data['consumerExit'] is None
  routes.append((consumer,producer,r['method'],{'android-targets':'629 -> current-android-targets.py:144-151,181-191 -> targets/ohos-prefix','prepared-inputs':'606-628 -> verified inputs, private copies and links','rg-inputs':'708-741 -> grep-description-before and provider dependencies'}[producer],{'output-utf8':'696 -> output-utf8.test.mjs:11-17','rg-inputs':'708-741: direct copy and reverse pin chain (prepared-inputs is declared, not a proven direct byte read)'}.get(consumer,'743-749 -> process-rg-description.test.mjs:7-28,44-50'),'STATIC_VERIFIED','BLOCKED_NOT_RUN','BLOCKED_NOT_RUN'))
assert len(routes)==14
with (D/'source-edges.csv').open('w') as f:
 w=csv.writer(f);w.writerow(['consumer','producer','method','producerSite','consumerSite','declaration','liveFail','liveMissing']);w.writerows(routes)
print('API blobs',len(remote),'Android static compatibility',res['base'],'origin hashes',len(actual),'Node members',len(members),'found at bounded paths',check,'verified edges',len(routes))
