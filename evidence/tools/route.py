#!/usr/bin/env python3
"""Cross-check the documented 530 commit, Git blob and independently documented archive SHA. No import or extraction."""
import hashlib,io,json,zipfile,datetime as dt,urllib.request as u,urllib.parse as parse,os,stat
from pathlib import Path
assert __debug__
C=Path('candidate');out=Path('evidence/inputs/origins');V=Path('verified-originals');sha=lambda data:hashlib.sha256(data).hexdigest(); now=lambda:dt.datetime.now(dt.timezone.utc).isoformat()
commit='530f183906be2a218b1b09000400e01c9a572dba';repo='ccch1mneyyy/dsh-Go';rel='runtime/ohos/lifecycle/index.mjs';blob='db02b5c85f8c3bcf41a3914681693c1b41dbe354';zipsha='ddbc4f5662bb1f1fc853612809a58bc1dc1e58c5207c73d251e50e23a88bd802'
info=dict(source='GitHub GraphQL query HistoricalSource and RouteDefinition, selected fields transcribed; docs/changelog.md:577 names the original project',repository=repo,isPrivate=False,commit=commit,commitTree='6e660d369c431fd951c2fca77732638936dcdfcf',file=rel,blob=blob,blobSize=9683,documentedSnapshotZip=zipsha,documentedIndexTree='c7f662d718e2a66f2641b447affbc64a2c3ff883',projectQueries={'giangnam728828-rgb/zichuan-assistant':'full commit and path both null','deepseek-ai/dsh-go':'NOT_FOUND','ccch1mneyyy/dsh-go':'public; commit and path resolved'},currentFileSHA256=sha((C/rel).read_bytes()),started=now())
class NoRedirect(u.HTTPRedirectHandler):
 def redirect_request(self,*args):return None
op=u.build_opener(u.ProxyHandler({}),NoRedirect());rawurl=f'https://raw.githubusercontent.com/{repo}/{commit}/{rel}'; zipurl=f'https://codeload.github.com/{repo}/zip/{commit}'
def read(k,url,limit):
 d=info[k]=dict(url=url,started=now());
 try:
  with op.open(url,timeout=55) as r:
   data=r.read(limit+1);d.update(http=r.status,bytes=len(data));assert len(data)<=limit and r.status==200
   d['sha256']=sha(data);return data
 except Exception as exc:d.update(errorType=type(exc).__name__,errorStatus=getattr(exc,'code',None))
 finally:d.update(ended=now())
def oid(kind,data):return hashlib.sha1(kind+b' '+str(len(data)).encode()+b'\0'+data).hexdigest()
def check(data,k):
 got=oid(b'blob',data);info[k]['blobObserved']=got;assert len(data)==9683 and got==blob and b'export function registerLifecycleRoutes' in data and sha(data)!=info['currentFileSHA256'];info[k]['fileSHA256']=sha(data)
def record():
 info['updated']=now();(out/'route-530.json').write_text(json.dumps(info,indent=2)+'\n')
raw=read('raw',rawurl,50000)
if raw:
 check(raw,'raw');(V/'530-lifecycle-index.mjs').write_bytes(raw)
record();z=read('snapshot',zipurl,170000000)
if z:
 info['snapshot']['matchesDocumentedZip']=sha(z)==zipsha
 with zipfile.ZipFile(io.BytesIO(z)) as f:
  entry=[e for e in f.infolist() if e.filename.partition('/')[2]==rel];assert len(entry)==1 and entry[0].file_size==9683;content=f.read(entry[0]);check(content,'snapshot');info['snapshot']['member']=entry[0].filename
  if raw:assert content==raw
  else:(V/'530-lifecycle-index.mjs').write_bytes(content)
  # Independent Git tree from ZIP names + bytes: original mode vs all regular files 0644. No Git writes.
  assert sum(e.file_size for e in f.infolist())<1200000000
  tree={};count=0
  for entry in f.infolist():
   if entry.is_dir():continue
   name=entry.filename.partition('/')[2];assert name;parts=name.split('/');node=tree
   for part in parts[:-1]:node=node.setdefault(part,{})
   mode=entry.external_attr>>16;data=f.read(entry);node[parts[-1]]=(b'120000' if stat.S_ISLNK(mode) else (b'100755' if mode&0o111 else b'100644'),oid(b'blob',data));count+=1
  def treehash(directory,flatten):
   parts=[]
   for name,value in directory.items():
    isdir=isinstance(value,dict);mode,ident=(b'40000',treehash(value,flatten)) if isdir else value
    if flatten and mode==b'100755':mode=b'100644'
    parts.append((name.encode()+(b'/' if isdir else b''),mode+b' '+name.encode()+b'\0'+bytes.fromhex(ident)))
   return oid(b'tree',b''.join(s for _,s in sorted(parts)))
  info['snapshot'].update(files=count,zipModesTree=treehash(tree,False),flatExecutableModesTree=treehash(tree,True))
record();print(json.dumps(info,indent=2))
