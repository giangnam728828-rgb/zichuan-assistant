"""Read-only inventory, no checkout, builds, product imports or test entrypoints.
Arguments: Git repo with all fixed objects, recovery ZIP, asset dir, new output dir.
"""
import csv,hashlib as H,io,json,subprocess as S,sys,zipfile
from pathlib import Path as P
if not __debug__: raise SystemExit('assertions required')
repo,recovery,assets,out=map(P,sys.argv[1:]);out.mkdir()
sha=lambda b:H.sha256(b).hexdigest()
def write(p,x): (out/p).write_text(json.dumps(x,ensure_ascii=False,indent=2)+'\n')
def git(*a):return S.check_output(['git','--no-replace-objects','-C',str(repo),*a])
def rows(b):return list(csv.DictReader(io.StringIO(b.decode('utf-8-sig'))))
def manifest(d,n):
 m={p:h for h,p in (s.split('  ',1) for s in d['SHA256SUMS.txt'].decode().splitlines())};assert len(m)==n and set(m)==set(d)-{'SHA256SUMS.txt'}
 for k,h in m.items():assert sha(d[k])==h,k
 return sha(d['SHA256SUMS.txt'])
def load(b):
 with zipfile.ZipFile(io.BytesIO(b)) as z:
  assert len(z.namelist())==len(set(z.namelist()));return {k:z.read(k) for k in z.namelist()}
head='f567728ac489115953ed7f110d2c3c39caaea68f'
items=[('431f86b811e060bfb91e8fc8b103a0e5d53af64d','ZA-P0-PR4B-POSTFIX-RECOVERY-001-T2-PINS-RAW-EVIDENCE-SUPPLEMENT-001',1),('46bde715dc738ced59d62bfab12fa8d117aa71c8','ZA-P0-PR4B-T2-PINS-READABLE-EVIDENCE-001',681),('fef76e6ce507ed0a6d1a8f7b36070d174a7b8cd8','ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-001',22),('af8c6a64b59b6b49a5bf7117ea185bd25b2f3aae','ZA-P0-PR4B-T2-PINS-AUDITOR-FIX-002',5)]
inputs=[];changes=[];datasets=[];parent=head
for c,name,count in items:
 prefix='evidence/'+name+'/';raw=git('cat-file','commit',c);assert H.sha1(b'commit %d\0'%len(raw)+raw).hexdigest()==c
 headers=raw.split(b'\n\n')[0].splitlines();assert [x[7:].decode() for x in headers if x.startswith(b'parent ')]==[parent]
 lines=git('diff-tree','--no-renames','--no-commit-id','-r','--name-status',parent,c).decode().splitlines();assert len(lines)==count and all(l.startswith('A\t'+prefix) for l in lines)
 subtree=git('rev-parse',c+':'+prefix[:-1]).strip().decode();assert git('rev-parse',items[-1][0]+':'+prefix[:-1]).strip().decode()==subtree
 d={};blobs=git('ls-tree','-r',c,'--',prefix).decode().splitlines();assert len(blobs)==count
 with S.Popen(['git','--no-replace-objects','-C',str(repo),'cat-file','--batch'],stdin=S.PIPE,stdout=S.PIPE) as proc:
  for l in blobs:
   meta,p=l.split('\t');mode,typ,oid=meta.split();assert typ=='blob' and p.startswith(prefix)
   proc.stdin.write(oid.encode()+b'\n');proc.stdin.flush();oid2,typ2,size=proc.stdout.readline().split();b=proc.stdout.read(int(size));assert proc.stdout.read(1)==b'\n' and H.sha1(b'blob '+size+b'\0'+b).hexdigest()==oid==oid2.decode()
   d[p[len(prefix):]]=b;inputs.append([c,p,len(b),sha(b),oid])
  proc.stdin.close();assert proc.wait()==0
 changes.append(dict(commit=c,parent=parent,commit_payload_sha256=sha(raw),tree=headers[0][5:].decode(),subtree=subtree,path=prefix,added=count,modified_or_deleted=0));parent=c;datasets.append(d);print(c,len(d),flush=True)
a,b,f,g=datasets;zbytes=next(iter(a.values()));assert sha(zbytes)=='68550207434a9fdc5ea7786d62e2b107531c52dfee21c1b43dd558a6d2754d53'
z=load(zbytes);checks={'raw':manifest(z,615),'readable':manifest(b,680),'fix001':manifest(f,21)}
assert checks['raw']=='b15033d97a6fd4fec9dc3d77feeaaae4621bf0700156356c7dfb9c5317e08394'
idx=rows(b['01-index/evidence-index.csv']);assert len(idx)==len(z)==616 and {x['original_path'] for x in idx}==set(z)
for x in idx:
 k=x['original_path'];v=z[k];assert v==b[x['export_path']] and sha(v)==x['original_sha256'] and len(v)==int(x['bytes']);inputs.append(['RAW:'+x['member_id'],k,len(v),sha(v),''])
rec=recovery.read_bytes();assert sha(rec)=='918bc18f8ff7f9e2bb76c0d6f0f55d1d1017b34010a11a799fae2c560108aa1c';r=load(rec);checks['recovery']=manifest(r,484);inputs.append(['external',recovery.name,len(rec),sha(rec),''])
for k,v in r.items():inputs.append(['recovery',k,len(v),sha(v),''])
for k,v in z.items():
 if k.startswith('records/') and k[8:] in r:assert v==r[k[8:]],k
patches={'00/head-to-v3.diff':'671ea044d1c3328263083a98704a3c882688bbba2cf1a6020f3dc8dad7c699e5','00/v3-to-postfix-tests.diff':'664df7012d7ea24212717590ae668327fbef0a2c71bbd42319f3edf60e532641'}
for k,h in patches.items():assert sha(r[k])==h
sides={}
for tag,count in [('head',8888),('candidate',8903)]:
 base='03-source/'+tag+'/';summ=json.loads(r[base+'summary.json']);m=r[base+'source.sha256'];assert summ['head']==head and len(m.splitlines())==summ['files']==count and sha(r[base+'git.status'])==summ['git_status']
 sides[tag]=dict(head=head,files=count,source_list_sha256=sha(m),canonical=summ['canonical_sha256'],git_status_sha256=summ['git_status'],diffs_in_order=patches if tag=='candidate' else {},standalone_candidate_commit=None)
assert json.loads(r['03-source/comparison.json'])['applied_once']==[k[3:] for k in patches]
assert b'--confirmed-native' in r['04-python/run-pair.py']
for k,h in [('manifest.json','21656d7739e6c4a692fa88ba327bc2d628e29548b8101bed7f7bbedd3e5b3a5b'),('rootfs-arm64-v8a.tar.xz','43d279dcee8a551d908fcb293c6c9b9cd57acf8b06e8f518e5e71b76d29aa7b1')]:
 p=assets/k
 with p.open('rb') as stream:digest=H.file_digest(stream,'sha256').hexdigest()
 assert digest==h and h.encode() in z['records/06-artifacts/artifact-manifest.json'];inputs.append(['external:original-assets',k,p.stat().st_size,h,''])
with (out/'inputs.csv').open('x',newline='') as t:
 w=csv.writer(t);w.writerow(['origin','path','bytes','sha256','git_blob']);w.writerows(inputs)
write('identity.json',dict(commits=changes,embedded_sha256_manifests=checks,zip_members=616,byte_identical_exports=616,recovery_members=485,original_definition_sides=sides,source_scope='historical records, no test trees created or executed',input_rows=len(inputs)))
print('616 ZIP members = 616 exports; 485 recovery members; original XZ + ABI manifest verified; input rows:',len(inputs))
