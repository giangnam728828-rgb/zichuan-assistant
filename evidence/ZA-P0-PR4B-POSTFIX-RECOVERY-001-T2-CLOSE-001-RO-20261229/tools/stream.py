"""Stream a separate archived XZ, not the support copies, and never unpack to disk."""
import sys,tarfile,lzma,hashlib,json,collections,io,zipfile,subprocess
from pathlib import Path
if not __debug__:raise SystemExit('assertions required')
repo,xz,out=map(Path,sys.argv[1:]);out.mkdir()
a='ZA-P0-PR4B-POSTFIX-RECOVERY-001-T2-PINS-RAW-EVIDENCE-SUPPLEMENT-001'
b=subprocess.check_output(['git','--no-replace-objects','-C',str(repo),'cat-file','blob',f'431f86b811e060bfb91e8fc8b103a0e5d53af64d:evidence/{a}/{a}.zip'])
assert hashlib.sha256(b).hexdigest()=='68550207434a9fdc5ea7786d62e2b107531c52dfee21c1b43dd558a6d2754d53'
z=zipfile.ZipFile(io.BytesIO(b));scan=json.loads(z.read('archive/scan.json'));targets=json.loads(z.read('index/targets-107.json'));decl=json.loads(z.read('index/absent-7.json'))
paths={j['archive_path']:j for j in targets};support={j['retained_entry_path'] for j in decl};wanted=set(paths)|support
class Count:
 def __init__(self,fp): self.fp=fp;self.n=0;self.h=hashlib.sha256()
 def read(self,n=-1):
  b=self.fp.read(n);self.n+=len(b);self.h.update(b);return b
index=z.open('archive/paths.jsonl');seen=set();counts=collections.Counter();observed={}
with xz.open('rb') as s:
 packed=Count(s)
 with lzma.LZMAFile(packed) as g:
  raw=Count(g)
  with tarfile.open(fileobj=raw,mode='r|',bufsize=1024*1024) as t:
   for i,m in enumerate(t,1):
    e=json.loads(next(index));name=m.name
    assert name not in seen and name==e['path'] and e['seq']==i,(i,name,e['path']);seen.add(name)
    typ='file' if m.isfile() else 'dir' if m.isdir() else 'symlink' if m.issym() else 'other';counts[typ]+=1
    assert [typ,m.size,m.offset,m.offset_data,m.linkname,m.mode]==[e[k] for k in ('type','bytes','offset','data_offset','link','mode')],(name,e)
    if m.isfile():
     h=hashlib.sha256();size=0;d=bytearray();fp=t.extractfile(m)
     while block:=fp.read(262144):
      h.update(block);size+=len(block)
      if name in wanted:d.extend(block)
     assert size==m.size and h.hexdigest()==e['sha256'],name
     if name in wanted:
      if name in paths:assert d==z.read('archive/members/'+name)==z.read(paths[name]['assembled_file'])
      if name in support:assert all(h.hexdigest()==j['retained_entry_sha256'] for j in decl if j['retained_entry_path']==name)
      observed[name]=dict(seq=i,bytes=size,sha256=h.hexdigest(),offset=m.offset_data)
    else:assert e['sha256'] is None and name not in wanted
  while raw.read(1048576):pass
 assert not packed.read(1)
assert not index.read() and len(seen)==58794==scan['entries'] and counts==scan['counts']
assert packed.n==scan['archive_bytes'] and packed.h.hexdigest()==scan['archive_sha256']=='43d279dcee8a551d908fcb293c6c9b9cd57acf8b06e8f518e5e71b76d29aa7b1'
assert raw.n==scan['tar_bytes'] and raw.h.hexdigest()==scan['tar_sha256']=='fbf7a4010e8cfcdfb772090c635421092ae8c9d2cbe7258ba327ae408418e5be'
assert support<=set(observed) and set(paths)-seen=={j['tar_path'] for j in decl} and len(set(paths)&seen)==100
result=dict(external_source=xz.name,xz_bytes=packed.n,xz_sha256=packed.h.hexdigest(),tar_bytes=raw.n,tar_sha256=raw.h.hexdigest(),all_entries=len(seen),types=counts,missing=sorted(set(paths)-seen),target_matches=len(set(paths)&seen),included_runtime_js_paths=sorted(support),observed=observed)
(out/'scan.json').write_text(json.dumps(result,indent=2)+'\n');print('Verified external XZ and complete tar stream,',len(seen),'unique paths;',counts,'; 100 targets + 7 absent. No files unpacked.')
