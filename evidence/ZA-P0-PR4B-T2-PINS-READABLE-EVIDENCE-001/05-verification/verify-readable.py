from pathlib import Path as P
import zipfile, json, csv, hashlib, io, tarfile, collections, sys, base64
if not __debug__: raise SystemExit('Do not use -O')
if len(sys.argv)!=3: raise SystemExit('Usage: python3 -I verify-readable.py ORIGINAL_ZIP DELIVERY_TASK_DIR')
ZIP=P(sys.argv[1]).resolve(); T=P(sys.argv[2]).resolve()
sha=lambda b:hashlib.sha256(b).hexdigest()
sha512=lambda b:hashlib.sha512(b).hexdigest()
def jld(n):return json.loads((T/n).read_bytes())
def rows(n):
    with (T/n).open(encoding='utf-8-sig',newline='') as f:return list(csv.DictReader(f))

def check(checks,name,expr,detail=''):
    assert expr,name+' '+str(detail)
    checks.append({'name':name,'result':'PASS','detail':detail})

checks=[];F={}
# original zip identity and CRC
zb=ZIP.read_bytes();assert sha(zb)=='68550207434a9fdc5ea7786d62e2b107531c52dfee21c1b43dd558a6d2754d53' and len(zb)==16254941
check(checks,'original ZIP SHA-256 and size',True,'16,254,941 bytes; SHA-256 matches declared')
z=zipfile.ZipFile(ZIP);infos=z.infolist();zn=[x.filename for x in infos]
assert len(infos)==len(set(zn))==616 and all(not x.is_dir() for x in infos)
assert z.testzip() is None
check(checks,'original ZIP CRC32 (all members)',True,'zipfile.testzip() returned None; 616/616')
ib=(T/'00-original-archive/SHA256SUMS.txt').read_bytes();ilines=ib.decode().splitlines();assert len(ilines)==615
imap=dict((n,h) for h,n in (l.split('  ',1) for l in ilines));assert set(imap)==set(zn)-{'SHA256SUMS.txt'}
zd={n:z.read(n) for n in zn}
for n,h in imap.items():assert sha(zd[n])==h,n
check(checks,'original internal SHA-256 manifest',True,'615/615 original internal entries match')
z.close()
# delivery index covers all zip members
idx=jld('01-index/evidence-index.json');assert idx['source_members']==idx['exported_members']==616 and len(idx['members'])==616
byorig={e['original_path']:e for e in idx['members']};assert set(byorig)==set(zn)
ir=rows('01-index/evidence-index.csv');assert len(ir)==616 and {x['original_path'] for x in ir}==set(zn)
am=rows('00-original-archive/archive-members.csv');assert len(am)==616 and {x['archive_path'] for x in am}==set(zn);byam={x['archive_path']:x for x in am}
for info in infos:
    e=byorig[info.filename];a=byam[info.filename];v=zd[info.filename]
    assert e['exported'] is True and e['bytes']==info.file_size==len(v) and e['original_sha256']==sha(v) and e['crc32']=='0x%08x'%info.CRC
    assert a['bytes']==str(info.file_size) and a['crc32']=='0x%08x'%info.CRC and a['exported']=='true' and a['original_sha256']==sha(v)
    assert (T/e['export_path']).read_bytes()==v and a['export_path']==e['export_path'] and not (T/e['export_path']).is_symlink()
    assert a['missing_reason']=='' and e['missing_reason']==''
check(checks,'all source members exported with SHA-256 and CRC32',True,'616/616 rows; all export bytes equal original ZIP bytes')
# UTF-8 split integrity
si=jld('01-index/split-index.json');split_by={e['original_path']:e for e in si['entries']}
ntext=0;nbin=0;need=set()
for n in zn:
    try:
        d=zd[n]; s=d.decode('utf-8');t=('\0' not in s) and not n.startswith('npm/') and not n.endswith('.bin')
    except UnicodeDecodeError:t=False
    if t:
        ntext+=1
        if len(zd[n])>si['limit_bytes']:need.add(n)
    else:nbin+=1
assert set(split_by)==need
for n,e in split_by.items():
    out=b'';cur=0
    for i,p in enumerate(e['parts'],1):
        assert p['seq']==i and p['byte_start']==cur and p['byte_end']==p['byte_start']+p['bytes']
        b=(T/p['path']).read_bytes();assert len(b)==p['bytes'] and sha(b)==p['sha256'];b.decode('utf-8');out+=b;cur=p['byte_end']
    assert cur==len(zd[n])==e['original_bytes'] and out==zd[n] and sha(out)==e['original_sha256'] and e['part_count']==len(e['parts'])
check(checks,'text/binary classification and deterministic split reassembly',True,{'text':ntext,'binary':nbin,'split_members':len(split_by),'parts':sum(len(e['parts']) for e in split_by.values()),'limit_bytes':si['limit_bytes']})
# target mapping and seven pruned targets
mp=jld('02-pins-source-and-output/target-mapping.json');assert len(mp)==107 and len({x['id'] for x in mp})==107
assert sum(x['observed']=='BYTE_IDENTICAL' for x in mp)==100 and sum(x['observed']=='ABSENT_IN_FULL_SCAN' for x in mp)==7
paths=[];pfile=T/'04-build-and-transform/archive/paths.jsonl'
for line in pfile.read_bytes().splitlines():paths.append(json.loads(line)['path'])
assert len(paths)==len(set(paths))==58794;pset=set(paths)
for e in mp:
    assert sha((T/e['original_export']).read_bytes())==e['original_sha256']
    assert sha((T/e['assembled_export']).read_bytes())==e['assembled_sha256']
    if e['observed']=='BYTE_IDENTICAL':
        assert e['archive_export'] and sha((T/e['archive_export']).read_bytes())==e['archive_sha256']==e['assembled_sha256'] and e['archive_path'] in pset
    else:assert e['archive_export'] is None and e['archive_path'] not in pset
proof=jld('04-build-and-transform/expected-pruned-proof.json');assert len(proof)==7 and {x['id'] for x in proof}=={x['id'] for x in mp if x['observed']=='ABSENT_IN_FULL_SCAN'}
missing_ret=[]
for e in proof:
    assert e['drop_reason']=='dev-metadata' and e['assembly_sha256']==sha((T/'02-pins-source-and-output'/e['assembly_path']).read_bytes())
    assert e['tar_path'] not in pset and e['archive_occurrences']==0
    if e['retained_entry_present_in_original_zip']:
        assert e['retained_entry_export'] and sha((T/e['retained_entry_export']).read_bytes())==e['retained_entry_sha256']
    else:missing_ret.append(e['id'])
assert missing_ret==['P041']
check(checks,'107 target mapping, 100 archive bytes and 7 prune proof',True,{'matched':100,'archive_absent':7,'retained_js_present':6,'retained_js_unavailable':missing_ret})
# npm integrity
pi=jld('03-npm-integrity/package-integrity.json');assert pi['count']==pi['matched']==88 and not pi['blocked']
lock=jld(pi['lock_file'])['packages']
for e in pi['entries']:
    b=(T/e['npm_file_export']).read_bytes();assert sha(b)==e['sha256']==sha(zd[e['npm_file_original']])
    h=hashlib.sha512(b).hexdigest();assert h==e['sha512_hex'] and ('sha512-'+base64.b64encode(bytes.fromhex(h)).decode())==e['integrity_original'] and lock[e['lock_key']]['integrity']==e['integrity_original']
check(checks,'88 npm tarballs SHA-256 and SHA-512 vs lock integrity',True,'88/88 OK; blocked=0')
jsc=jld('03-npm-integrity/source-js-check.json');assert jsc['expected_sha256']==jsc['actual_sha256']=='d6d3115d4584a236746929d654ede98a0bc365fa4247567ba110971657fd7f90'
assert sha((T/jsc['direct_export']).read_bytes())==jsc['actual_sha256']==sha((T/jsc['original_export']).read_bytes())
check(checks,'original dsh-fs-local JS hash',True,jsc['actual_sha256'])
# build/transform indexes
hc=rows('04-build-and-transform/hunks-555.csv');assert len(hc)==555 and len({x['hunk_id'] for x in hc})==555
pc=rows('04-build-and-transform/patches-159.csv');assert len(pc)==159 and sum(int(x['hunks']) for x in pc)==555 and sum(int(x['transitions']) for x in pc)==220
tc=rows('04-build-and-transform/index/transitions-220.csv');assert len(tc)==220 and len({x['step'] for x in tc})==220 and sum(int(x['hunks']) for x in tc)==555
for x in pc:
    assert sha((T/x['export_path']).read_bytes())==x['patch_sha256']
    assert sum(1 for h in hc if h['patch']==x['patch'])==int(x['hunks'])
js=rows('04-build-and-transform/runtime-js-hashes.csv');assert len(js)==100 and all(x['match']=='true' for x in js)
check(checks,'159 patches / 220 transitions / 555 hunks / 100 runtime target hashes',True,{'patches':159,'transitions':220,'hunks':555,'runtime_js_matches':100})
# historical warnings and old strict result preserved
warn=jld('04-build-and-transform/records/06-artifacts/warnings.json');assert len(warn)==23
d1=(T/'04-build-and-transform/records/08-regression/t6/D1/stdout.log').read_bytes();assert d1.count(b'logger.warn')==2 and d1.count(b'[loopback-url-redacted]')==1
ident=jld('04-build-and-transform/records/06-artifacts/identity.json');init=jld('04-build-and-transform/records/06-artifacts/initial-discrepancy.json')
assert ident['strict_all_pins']=='NOT_SATISFIED' and init['exit']==1
check(checks,'original warnings and strict pins record preserved',True,{'ELf_warnings':23,'D1_warning_lines':2,'strict_old_exit':1,'strict_old_status':ident['strict_all_pins']})
# no symlink and complete file tree basic checks
link=None
for p in T.rglob('*'):
    if p.is_symlink():link=str(p);break
assert link is None
check(checks,'no symbolic links in delivery',True,'0')
print(json.dumps({'status':'PASS','checks':checks,'counts':{'member_count':616,'text_members':ntext,'binary_members':nbin,'split_members':len(split_by),'split_parts':sum(len(e['parts']) for e in split_by.values()),'targets':107,'archive_matches':100,'pruned':7,'retained_js_available':6,'retained_js_unavailable':1,'npm_packages':88,'patches':159,'transitions':220,'hunks':555,'runtime_js_matches':100,'paths_index_entries':58794},'unavailable_retained_js':missing_ret},ensure_ascii=False,indent=2))
