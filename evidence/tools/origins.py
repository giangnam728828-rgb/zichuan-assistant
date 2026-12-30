#!/usr/bin/env python3
"""Public, pinned provenance probes only. No installation. No guessed file URLs or alternate hosts."""
import datetime as dt,hashlib,io,json,os,subprocess as sp,tarfile,tempfile,urllib.request as req,urllib.error as err,urllib.parse as parse,zipfile
from pathlib import Path
assert __debug__
W=Path.cwd();O=W/'evidence/inputs/origins';O.mkdir(); C=W/'candidate';R='https://atomgit.com/oh-flutter/path_provider.git';suffix='2.1.6-ohos.2';commit='3905829ce2fe2cd51e8439512b3db7993521c371'; node='https://nodejs.org/dist/v24.22.1/'; archive='node-v24.22.1.tar.xz'; nh='4f5379796280cdaeb0c2f358fd04b6a16cc4fb7dfa83b5a8c91a9d963b435231'
sha=lambda x:hashlib.sha256(x).hexdigest(); now=lambda:dt.datetime.now(dt.timezone.utc).isoformat()
def put(k,d):
 (O/(k+'.json')).write_text(json.dumps(d,indent=2,ensure_ascii=False)+'\n');print(k,d['outcome'],flush=True)
class Strict(req.HTTPRedirectHandler):
 def redirect_request(self,request,fp,code,msg,headers,newurl):
  old=parse.urlsplit(request.full_url);new=parse.urlsplit(newurl)
  if new.scheme!='https' or new.netloc!=old.netloc:raise ValueError('redirect outside pinned HTTPS origin, not followed')
  return super().redirect_request(request,fp,code,msg,headers,newurl)
client=req.build_opener(req.ProxyHandler({}),Strict())
def probe(k,url,limit,pin=None,verify=None):
 d={'started':now(),'url':url,'pin':pin,'scope':'GET to documented HTTPS origin, sha256 over response, no provision to Gates, no execution'}
 try:
  with client.open(url,timeout=22) as f:
   d.update(http=f.status,contentType=f.headers.get_content_type());data=f.read(limit+1);assert len(data)<=limit and f.status==200
  d.update(bytes=len(data),sha256=sha(data));d['outcome']='RESPONSE_RECEIVED'
  if pin and sha(data)!=pin:d['outcome']='PIN_MISMATCH_NOT_USED';return False
  if verify:verify(d,data)
  d['outcome']='PIN_MATCH' if pin else 'CHECKSUM_ENTRY_MATCH';return True
 except Exception as ex:
  d.update(outcome='UNVERIFIED',errorType=type(ex).__name__)
  if isinstance(ex,err.HTTPError):d.update(http=ex.code)
  elif isinstance(ex,err.URLError):d['reasonType']=type(ex.reason).__name__
  elif type(ex)==ValueError and 'redirect outside' in str(ex):d['reason']='cross-origin redirect was not followed'
  return False
 finally:d['ended']=now();put(k,d)
def sums(d,data):
 matches=[line for line in data.decode().splitlines() if line.split()[-1:]==[archive]];assert len(matches)==1 and matches[0].split()[0]==nh;d['matchingLine']=matches[0];(O/'official-SHASUMS256.txt').write_bytes(data)
def embed(d,data):
 with zipfile.ZipFile(io.BytesIO(data)) as z:
  members=[x for x in z.infolist() if Path(x.filename).name=='flutter_embedding_release.har']; assert len(members)==1 and members[0].file_size==294449
  har=z.read(members[0]); d.update(member=members[0].filename,memberBytes=len(har),memberSHA256=sha(har));assert sha(har)==lock['harSha256'];(W/'verified-originals/flutter_embedding_release.har').write_bytes(har)
def tiny(d,data):
 with tarfile.open(fileobj=io.BytesIO(data),mode='r:gz') as t:d['memberCount']=len(t.getmembers());assert 'tinyemu-2019-12-21/Makefile' in t.getnames()
 (W/'verified-originals/tinyemu-2019-12-21.tar.gz').write_bytes(data)
def nodecheck(d,data):
 with tarfile.open(fileobj=io.BytesIO(data),mode='r:xz') as t:
  files={x.name:x for x in t if x.isfile() and (x.name.startswith('node-v24.22.1/deps/undici/') or x.name=='node-v24.22.1/src/node_version.h')};d['selectedCount']=len(files);assert 'node-v24.22.1/src/node_version.h' in files and 'node-v24.22.1/deps/undici/undici.js' in files
 (W/'verified-originals'/archive).write_bytes(data)
(W/'verified-originals').mkdir(); lock=json.loads((C/'tooling/ohos/embedding-fixes/pasteboard-settlement.json').read_text())['upstream'];tinylock=json.loads((C/'tooling/ohos/research/tinyemu-poweroff/source-lock.json').read_text());probe('tinyemu',tinylock['archiveUrl'],4000000,tinylock['archiveSha256'],tiny)
probe('embedding','https://atomgit.com/oh-flutter/flutter_flutter/releases/download/3.47.9-ohos-1.0.0/ohos-arm64-release-artifacts.zip',17000000,lock['releaseArchiveSha256'],embed)
# Only verify the repository-declared Git tag; do not ask for credentials or guess a raw file location.
env=dict(PATH='/usr/bin:/bin',HOME=str(W/'control'),GIT_CONFIG_GLOBAL='/dev/null',GIT_CONFIG_NOSYSTEM='1',GIT_TERMINAL_PROMPT='0',GIT_ASKPASS='/bin/false',LC_ALL='C');d=dict(url=R,tag=suffix,expected=commit,started=now(),outcome='UNVERIFIED')
def git(*args):
 p=sp.run(['git','-c','http.followRedirects=false','-c','credential.helper=',*args],env=env,capture_output=True,timeout=40);d.setdefault('steps',[]).append({'operation':args[0],'exit':p.returncode});p.check_returncode();return p.stdout
try:
 ref='refs/tags/'+suffix; refs=git('ls-remote',R,ref,ref+'^{}').decode().splitlines();pairs={a[1]:a[0] for a in (line.split() for line in refs) if len(a)==2 and a[1] in (ref,ref+'^{}')};d['refs']=pairs;assert pairs.get(ref+'^{}',pairs.get(ref))==commit
 bare=str(W/'path-source.git');git('clone','--bare','--depth','1','--single-branch','--branch',suffix,R,bare);assert git('-C',bare,'rev-parse','HEAD').decode().strip()==commit
 candidates=[x for x in git('-C',bare,'ls-tree','--name-only','-r','-z',commit).decode().split('\0') if Path(x).name=='PathProviderPlugin.ets'];assert candidates;d['members']={}
 for filename in candidates:
  data=git('-C',bare,'cat-file','blob',commit+':'+filename);d['members'][filename]=sha(data)
  if sha(data)=='2f83e9198c035b9b3c9a1947fd759296e7445dc82d75d22065a2b99f8a74023d':d['outcome']='PIN_MATCH';(W/'verified-originals/PathProviderPlugin.ets').write_bytes(data)
except Exception as ex:d['errorType']=type(ex).__name__
d['ended']=now();put('path-provider',d)
if probe('node-checksums',node+'SHASUMS256.txt',200000,verify=sums):probe('node-archive',node+archive,95000000,nh,nodecheck)
else:put('node-archive',{'outcome':'NOT_RUN','reason':'official checksum list entry not verified; archive GET suppressed','url':node+archive,'pin':nh})
