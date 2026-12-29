"""Reconcile immutable evidence only. No checkout, builds or product code execution.
Recompute historical byte hashes in memory, not a strict patch application.
"""
import base64,collections,csv,hashlib,io,json,re,subprocess,sys,tarfile,zipfile
from pathlib import Path as P,PurePosixPath as Pure
if not __debug__:raise SystemExit('assertions required')
repo,abi,inv,scan,out=map(P,sys.argv[1:]);out.mkdir()
sha=lambda x:hashlib.sha256(x).hexdigest()
def csvrows(b):return list(csv.DictReader(io.StringIO(b.decode('utf-8-sig'))))
def table(n,rows):
 with (out/n).open('x',encoding='utf-8-sig',newline='') as t:
  w=csv.DictWriter(t,fieldnames=list(rows[0]));w.writeheader();w.writerows(rows)
def dump(n,d): (out/n).write_text(json.dumps(d,indent=2,ensure_ascii=False)+'\n')
identity=json.loads((inv/'identity.json').read_bytes());inputs={(r['origin'],r['path']):r['sha256'] for r in csvrows((inv/'inputs.csv').read_bytes())}
def fixed(i,path):
 info=identity['commits'][i];c=info['commit'];key=info['path']+path
 b=subprocess.check_output(['git','--no-replace-objects','-C',str(repo),'cat-file','blob',c+':'+key]);assert sha(b)==inputs[c,key];return b
raw=fixed(0,'ZA-P0-PR4B-POSTFIX-RECOVERY-001-T2-PINS-RAW-EVIDENCE-SUPPLEMENT-001.zip');assert sha(raw)=='68550207434a9fdc5ea7786d62e2b107531c52dfee21c1b43dd558a6d2754d53'
with zipfile.ZipFile(io.BytesIO(raw)) as z:d={p:z.read(p) for p in z.namelist()}
def obj(p):return json.loads(d[p])
M={r['original_path']:r['member_id'] for r in csvrows(fixed(1,'01-index/evidence-index.csv'))}
X=json.loads(scan.read_bytes());ab=abi.read_bytes();assert sha(ab)==inputs['external:original-assets','manifest.json'];am=json.loads(ab)
A='records/06-artifacts/';B='records/05-build-1/';R='runtime/patches/';v='0.2.2-rc.1'
ps=obj(R+'pins.json');order=obj(B+'dsh-patches.json');tr=obj(B+'dsh-patch-target.json');rt=obj(A+'runtime.json');br=obj('records/build-report.json')
series=[l.strip() for l in d[R+'series'].decode().splitlines() if l.strip() and not l.strip().startswith('#')]
assert len(series)==len(set(series))==201 and len(order)==len(set(order))==159 and sorted(set(series)-set(order))==tr['excluded']
assert [n for n in series if n in ps['targetSets']['android']]==tr['selected']==am['dshPatches']==rt['dshPatches']==order
assert tr['target']==tr['inputs']['target']=='android' and am['abi']=='arm64-v8a' and tr['dshVersion']==tr['inputs']['dshVersion']==rt['dshVersion']==am['dshVersion']==v
assert am['rootfsSha256']==br['archiveSha256']==X['xz_sha256'] and am['tarSha256']==br['tarSha256']==X['tar_sha256'] and br['counts']==X['types']
assert sha(json.dumps(tr['inputs'],sort_keys=True,separators=(',',':')).encode())==tr['inputSha256']=='35991666d892239aef6a5a10c124a35f924f63d0b8f2c3cc27ad14c8c1782da6'
assert tr['inputs']['companionSha256']==sha(d['runtime/session-deletion/core.mjs'])
source={p:h for h,p in (s.split('  ',1) for s in d['records/03-source/candidate/source.sha256'].decode().splitlines())}
assert len(source)==8903 and all(sha(data)==source[k] for k,data in d.items() if k.startswith('runtime/'))
assert sha(d['records/03-source/candidate/source.sha256'])==identity['original_definition_sides']['candidate']['source_list_sha256']
assert {R+n for n in order}=={n for n in d if n.endswith('.diff')}
for n,j in zip(order,tr['inputs']['patches'],strict=True):assert n==j['name'] and sha(d[R+n])==j['sha256'] and ps['patches'][n][v]==j['pins']
start=obj(B+'start.json');end=obj(B+'exit.json');assert start['cmd']==['runtime/build-runtime.sh','arm64-v8a'] and 'PRUNE_DEV_METADATA' not in start['env'] and obj(B+'before.json')==obj(B+'after.json')
assert int(d[B+'build.code'])==end['exit']==0 and all(sha(d[B+'build.'+k])==end[k+'_sha256'] for k in ('stdout','stderr'))
for p,check in {'records/historical-launcher.py.original':{38:'env=env',41:'sp.run(cmd,env=env'},'runtime/build-runtime.sh':{63:'${PRUNE_DEV_METADATA:-1}',515:'== 1 ]] && prune=(--prune-dev-metadata)',520:'"${prune[@]}"'},'runtime/lib/rtbuild.py':{945:'if prune_dev:',946:'"/typescript/" not in "/" + rel and low.endswith((".d.ts"',947:'return "dev-metadata"',1675:'drop_reason(rel, abi, args.prune_dev_metadata)',1678:'continue',1693:'dsh_drop_reason'}}.items():
 for line,s in check.items():assert s in d[p].decode().splitlines()[line-1]
assert br['dropped']['dev-metadata']==79510109
lock=obj('runtime/locks/dsh-0.2.2-rc.1/package-lock.json')['packages'];packages=obj('index/packages.json');values={};ids={};assert len(packages)==88
for pk in packages:
 k=pk['lock_key'];buf=d[pk['npm_file']];assert sha(buf)==pk['sha256'] and 'sha512-'+base64.b64encode(hashlib.sha512(buf).digest()).decode()==pk['integrity']==lock[k]['integrity']
 with tarfile.open(fileobj=io.BytesIO(buf),mode='r:gz') as tf:
  want=pk['members'];seen=set();meta=0
  for e in tf:
   if e.name=='package/package.json':
    m=json.loads(tf.extractfile(e).read());meta+=1;assert m['name']==pk['name'] and m['version']==pk['version']==lock[k]['version']
   if e.name in want:
    r=want[e.name];p=r['path'];assert e.isfile() and e.name not in seen and p not in values and p==k+'/'+e.name.removeprefix('package/');seen.add(e.name)
    values[p]=tf.extractfile(e).read();assert values[p]==d['original/'+p] and sha(values[p])==r['sha256'];ids[p]=r['id']
  assert meta==1 and seen==set(want)
assert len(values)==len(set(ids.values()))==107
jsinput='node_modules/@deepseek-ai/dsh-fs-local/lib/index.js';assert sha(values[jsinput])=='d6d3115d4584a236746929d654ede98a0bc365fa4247567ba110971657fd7f90'
print('Identity: DSH',v,am['runtimeVersion'],'Android 159/201; 88 SRI; 107 original files, including unpatched fs-local in RAW.',flush=True)
# Freeze the old reports verbatim; their exit codes remain historical, not this program's return code.
hist=out/'history';hist.mkdir()
for name in ['position-mismatches.csv','transitions-220.jsonl','strict.exit','strict.stdout.txt','strict.stderr.txt','diagnose.exit','diagnose.stderr.txt']:
 (hist/name).write_bytes(fixed(2,'results/'+name))
for p in [A+'warnings.json',A+'initial-discrepancy.json',A+'identity.json','records/08-regression/t6/D1/stdout.log']:(hist/P(p).name).write_bytes(d[p])
(hist/'u09-correction.json').write_bytes(fixed(3,'u09-correction.json'))
assert int((hist/'strict.exit').read_bytes())==int((hist/'diagnose.exit').read_bytes())==obj(A+'initial-discrepancy.json')['exit']==1 and obj(A+'identity.json')['strict_all_pins']=='NOT_SATISFIED'
assert len(br['warnings'])==23 and br['warnings']==obj(A+'warnings.json') and all('ELF LOAD align None < 16 KiB' in x for x in br['warnings'])
ev=[json.loads(s[6:]) for s in (hist/'stdout.log').read_text().splitlines() if s.startswith('EVENT ')];assert [x['n'] for x in ev if x['type']=='logger.warn' and x['name']=='hmr']==[15,16]
steps=list(map(json.loads,(hist/'transitions-220.jsonl').read_bytes().splitlines()));mism=csvrows((hist/'position-mismatches.csv').read_bytes());hunks=csvrows(fixed(1,'04-build-and-transform/hunks-555.csv'));log=d[B+'build.stderr'].decode().splitlines();idx=csvrows(d['index/transitions-220.csv'])
assert len(steps)==len(idx)==sum('.diff: patched ' in l for l in log)==220 and len(hunks)==555 and len(mism)==43
history=collections.defaultdict(list);offsets=collections.defaultdict(list);deviations=[];hi=0;errors=[];edges=[]
for i,(s,r) in enumerate(zip(steps,idx,strict=True),1):
 assert all(str(s[k])==val for k,val in r.items()) and s['step']==i and s['result']=='BYTE_CHAIN_MATCH'
 n=s['path'];name=s['patch'];pin=ps['patches'][name][v][n];p=s['id'];orig=values[n];lines=d[R+name].splitlines(keepends=True);edges.append((name,n))
 assert p==ids[n] and name==order[s['patch_no']-1] and s['patch_sha256']==sha(d[R+name])
 assert sha(orig)==s['before_recomputed']==s['before_pin']==pin['before'] and len(s['positions'])==s['hunks']
 cursor=0;buf=bytearray();bad=[];delta=0
 for pos in s['positions']:
  a=hunks[hi];hi+=1;hid=pos['id'];line=pos['diff_line'];assert hid==a['hunk_id']==f'H{hi:03}' and int(a['transition'])==i and a['path']==n and int(a['diff_header_line'])==line
  match=re.match(rb'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@',lines[line-1]);assert match
  assert [int(x or 1) for x in match.groups()]==[pos[x] for x in ('old_start','old_count','new_start','new_count')]
  chunk=lines[line:int(a['diff_end_line'])];assert all(x[0:1] in (b' ',b'-',b'+') for x in chunk)
  lft=b''.join(x[1:] for x in chunk if x[0:1]!=b'+');rgt=b''.join(x[1:] for x in chunk if x[0:1]!=b'-')
  assert sha(lft)==a['old_sha256']==pos['old_sha256'] and sha(rgt)==a['new_sha256']==pos['new_sha256']
  o=pos['old_byte'];assert cursor<=o and orig[o:o+len(lft)]==lft;buf.extend(orig[cursor:o]);assert len(buf)==pos['new_byte'] and pos['prior_delta']==delta
  assert orig.count(b'\n',0,o)+1==pos['actual_old'] and buf.count(b'\n')+1==pos['actual_new']
  buf.extend(rgt);cursor=o+len(lft);delta+=pos['new_count']-pos['old_count'];off=pos['actual_old']-pos['old_start'];assert off==pos['actual_new']-pos['new_start']
  if off:
   x=mism[len(deviations)];assert (x['hunk'],int(x['step']),x['target'],x['patch'],x['path'],int(x['offset']))==(hid,i,p,name,n,off)
   assert all(int(x[k])==pos[k] for k in ['diff_line','old_start','actual_old','new_start','actual_new','prior_delta']);assert pos['strict']=='POSITION_MISMATCH'
   deviations.append(hid);offsets[p].append(hid);bad.append(hid)
  else:assert pos['strict']=='MATCH'
 buf.extend(orig[cursor:]);values[n]=bytes(buf);assert sha(buf)==s['after_pin']==s['after_recomputed']==pin['after']
 assert s['strict']==('FAIL' if bad else 'MATCH') and s['log_line']==i+7 and log[i+6]==f"{name}: patched {n} ({pin['before'][:12]} -> {pin['after'][:12]})"
 if bad:errors.append(i)
 history[n].append(s)
assert len(set(edges))==len(edges)==220 and set(edges)=={(pt,k) for pt in order for k in ps['patches'][pt][v]}
assert (hi,len(deviations),len(errors),len(offsets),len({j['patch'] for j in mism}),errors[0],deviations[0])==(555,43,19,9,19,85,'H194')
print('220 byte chains; historical positions 512/555 match, 43 differ; strict FAIL preserved.',flush=True)
C=json.loads((hist/'u09-correction.json').read_bytes());assert C['corrected_status']=='PARTIALLY_AVAILABLE / SUPPORT_COPY_PRESENT' and C['direct_export']['path'] not in d
for fname in ['unavailable-evidence.csv','unavail-evidence.csv']:assert b'U09,P041 retained runtime JS bytes,UNAVAILABLE,' in fixed(1,'05-verification/'+fname)
for supp in C['support_copies']:
 b=d[supp['path']];assert M[supp['path']]==supp['member_id'] and len(b)==supp['bytes']==284 and sha(b)==supp['sha256']=='14106d660103de2db746964fbb5be90c5eb2a7ff736779e2501e9faff956cbf5'
assert len(C['support_copies'])==2 and d[C['support_copies'][0]['path']]==d[C['support_copies'][1]['path']]
final=obj(A+'final-pins.json');pruned={x['id']:x for x in obj('index/absent-7.json')};targets=obj('index/targets-107.json');assert len(targets)==len(final)==107 and set(final)==set(values)
assert set(X['missing'])=={'opt/dsh/'+k['name'] for k in obj(A+'initial-discrepancy.json')['all_issues']}=={q['tar_path'] for q in pruned.values()}
source_rows=[];product=[];cuts=[]
def asm(k):return d[('assembled/' if k in values else 'assembly-support/')+k]
for j,t in enumerate(targets,1):
 p=t['id'];path=t['full_path'];tar=t['archive_path'];n=tar.removeprefix('opt/dsh/');chain=history[n];f=final[n];pin=chain[-1]['after_pin'];data=d['assembled/'+n];actual=sha(data)
 assert p==ids[n]==f'P{j:03}' and path=='/'+tar and t['assembled_file']=='assembled/'+n and t['original_file']=='original/'+n
 assert [s['step'] for s in chain]==t['steps'] and chain[0]['before_pin']==t['npm_sha256']==sha(d[t['original_file']])
 assert f['last_patch']==chain[-1]['patch'] and actual==pin==f['pin']==f['assembled']==t['assembled_sha256'] and data==values[n] and len(data)==t['assembled_bytes']
 source_rows.append(dict(id=p,path=path,first_declared_sha256=chain[0]['before_pin'],original_sha256=sha(d[t['original_file']]),last_declared_sha256=pin,assembled_sha256=actual,assembled_bytes=len(data),missing=False,hash_conflict=False,byte_result='MATCH',steps=';'.join(map(str,t['steps'])),last_patch=f['last_patch'],strict_position_deviations=';'.join(offsets.get(p,[])) or 'NONE',npm=t['tarball'],npm_member=t['npm_member'],raw_assembly=t['assembled_file'],raw_id=M[t['assembled_file']]))
 if p not in pruned:
  e=X['observed'][tar];member='archive/members/'+tar;export=d[member];assert f['status']==t['previous_classification']=='MATCH' and t['occurrences']==1 and member==t['archive_file']
  assert pin==f['tar']==f['actual']==t['archive_sha256']==e['sha256']==sha(export) and export==data and e['bytes']==t['archive_bytes']==len(export)
  assert e['seq']==t['index_line'] and e['offset']==t['archive_data_offset']
  product.append(dict(id=p,path=path,target_bytes=len(data),actual_bytes=e['bytes'],declared_sha256=pin,raw_member_sha256=sha(export),external_xz_member_sha256=e['sha256'],occurrences=1,result='MATCH',raw_id=M[member],raw_export=member,tar_path=tar,tar_data_offset=e['offset'],tar_sequence=e['seq']))
  continue
 q=pruned[p];proof=q['declaration_proof'];dec=proof['declaration'];ref=proof['via_types_index'];pkg=proof['package_json'];root=Pure(pkg).parent
 assert f['status']=='ABSENT_IN_ARCHIVE' and f['tar'] is f['actual'] is t['archive_sha256'] is t['archive_bytes'] is None
 assert tar in X['missing'] and 'archive/members/'+tar not in d and q['archive_occurrences']==t['occurrences']==0 and f['drop_reason']==q['drop_reason']=='dev-metadata'
 assert t['previous_classification']==q['classification_from_previous']=='EXPECTED_PRUNED' and path.endswith('.d.ts') and '/typescript/' not in path and dec['file']==n and q['assembly_sha256']==pin
 assert asm(pkg)==d['archive/support/opt/dsh/'+pkg] and sha(asm(pkg))==proof['package_json_sha256'];exp=json.loads(asm(pkg))['exports'][proof['exports_key']]
 assert exp['types']==proof['types'] and str(root/exp['types'])==(ref['file'] if ref else n) and exp['default']==proof['default'] and exp['default'].endswith('.js')
 for link in [dec,ref]:
  if link:
   a=asm(link['file']);assert sha(a)==link['sha256'] and a.decode().splitlines()[link['line']-1].strip()==link['text']
 js=str(root/exp['default']);jtar='opt/dsh/'+js;je=X['observed'][jtar];assert jtar==q['retained_entry_path'] and je['sha256']==sha(asm(js))==proof['js_sha256']
 direct='archive/members/'+jtar
 if p=='P041':assert direct==C['direct_export']['path'] and je['seq']==7265 and je['sha256']==C['support_copies'][0]['sha256']
 else:assert sha(d[direct])==je['sha256']
 cuts.append(dict(id=p,path=path,assembly_bytes=len(data),declared_sha256=pin,assembly_sha256=actual,original_strict=f['status'],prior_layer=q['classification_from_previous'],archive_occurrences=0,archive_sha256='ABSENT',drop_reason=q['drop_reason'],effective_value='1 (derived; no explicit key)',rule=proof['rule'],locations=proof['rule_lines'],declaration_line=dec['line'],declaration_text=dec['text'],meaning=proof['meaning'],via_types_index=(ref['file']+':'+str(ref['line'])+' '+ref['text']) if ref else 'direct',package_json=pkg,exports_key=proof['exports_key'],types=exp['types'],default=exp['default'],runtime_js='/'+jtar,js_sha256=je['sha256'],js_xz_seq=je['seq'],js_raw_direct=M.get(direct,'ABSENT'),js_raw_evidence=C['corrected_status']+' M0107;M0219' if p=='P041' else 'DIRECT',classification_conflict='NONE (U09 scope corrected separately)' if p=='P041' else 'NONE',limits='no explicit env key or per-file prune log',result='EXPECTED_PRUNED'))
assert [len(l) for l in (source_rows,product,cuts)]==[107,100,7] and sum(x['assembly_bytes'] for x in cuts)==85500
assert sum(r['assembled_bytes'] for r in source_rows)==7385027 and sum(r['actual_bytes'] for r in product)==7299527
for n,rows in [('source-107.csv',source_rows),('product-100.csv',product),('pruned-7.csv',cuts)]:table(n,rows)
dump('summary.json',dict(source=107,product=100,expected_pruned=[r['id'] for r in cuts],unexplained_missing=0,hash_conflicts=0,broken_byte_links=0,transitions=220,chain_links=113,matching_positions=512,mismatches=len(deviations),steps_with_mismatch=errors,affected_ids=offsets,strict_position_exit=1,initial_pins_exit=1,initial_result='NOT_SATISFIED',historical_elf=23,historical_D1_HMR=2,U09=C['corrected_status'],new_external_xz_scan=True,role='evidence reconciliation only',python='BLOCKED / NOT_RUN',T2='BLOCKED / NOT_GRANTED'))
print('Reconciled source 107, product 100, expected pruned 7; strict Pins historical exit 1 NOT_SATISFIED. No acceptance.')
