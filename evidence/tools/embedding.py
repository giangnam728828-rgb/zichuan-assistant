#!/usr/bin/env python3
"""Verify direct HTTPS release and nested member. Per check-arkts.sh:136-141,155-158.
Only follow the observed AtomGit-provided redirect to the distribution host. No signed URLs logged."""
import datetime as dt,urllib.request as u,urllib.parse as p,hashlib,io,zipfile,tarfile,json
from pathlib import Path
assert __debug__
E=Path('evidence/inputs/origins'); pin=json.loads(Path('candidate/tooling/ohos/embedding-fixes/pasteboard-settlement.json').read_text())['upstream']; url=json.loads((E/'embedding.json').read_text())['url'];assert url=='https://atomgit.com/oh-flutter/flutter_flutter/releases/download/3.47.9-ohos-1.0.0/ohos-arm64-release-artifacts.zip'
now=lambda:dt.datetime.now(dt.timezone.utc).isoformat(); d=dict(started=now(),url=url,redirects=[],outcome='UNVERIFIED')
class Redirect(u.HTTPRedirectHandler):
 def redirect_request(self,request,fp,code,msg,headers,newurl):
  to=p.urlsplit(newurl);assert to.scheme=='https' and to.netloc=='file-cdn.gitcode.com' and not d['redirects'];d['redirects'].append({'code':code,'host':to.hostname});return super().redirect_request(request,fp,code,msg,headers,newurl)
try:
 with u.build_opener(u.ProxyHandler({}),Redirect()).open(url,timeout=30) as response:
  d['http']=response.status;assert response.status==200;data=response.read(15485642)
 d['bytes']=len(data);d['sha256']=hashlib.sha256(data).hexdigest();assert len(data)==15485641 and d['sha256']==pin['releaseArchiveSha256']
 with zipfile.ZipFile(io.BytesIO(data)) as z:
  entries=[x for x in z.infolist() if Path(x.filename).name=='flutter_embedding_release.har'];assert len(entries)==1 and entries[0].file_size==294449;har=z.read(entries[0]);d.update(member=entries[0].filename,memberBytes=len(har),memberSHA256=hashlib.sha256(har).hexdigest());assert d['memberSHA256']==pin['harSha256']
 with tarfile.open(fileobj=io.BytesIO(har)) as t:
  d['memberChecks']={}
  for fix in json.loads(Path('candidate/tooling/ohos/embedding-fixes/pasteboard-settlement.json').read_text())['fixes']:
   name=fix['target'];h=hashlib.sha256(t.extractfile(name).read()).hexdigest();d['memberChecks'][name]=h;assert h==fix['beforeSha256']
 with Path('verified-originals/flutter_embedding_release.har').open('xb') as out:out.write(har)
 d['outcome']='PIN_MATCH'
except Exception as ex:d.update(errorType=type(ex).__name__,httpError=getattr(ex,'code',None))
d['ended']=now();(E/'embedding-official-distribution.json').write_text(json.dumps(d,indent=2)+'\n');print(d)
