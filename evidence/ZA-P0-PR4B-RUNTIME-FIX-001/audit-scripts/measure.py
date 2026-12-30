from gate import *
import runpy, tempfile, shutil
m=runpy.run_path(str(repo/'runtime/tests/run-suite-profile.py'))
orig=m['HERE']; target=E/'pair-experiments';target.mkdir(exist_ok=True)
ident=json.loads((E/'06-build/identity.json').read_bytes());pk=json.loads((repo/lock).read_bytes())['packages'];pins={k:pk['node_modules/'+k]['version'] for k in ('@deepseek-ai/schemastery','@deepseek-ai/dsh-tools')}
for config in sys.argv[1:]:
 name,mode=config.split(':');d=target/name;d.mkdir();obs=(orig/'profile-disposals.mjs').read_text();driver=m['DRIVER'].read_text();put(d/'run-suite-profile.py',(orig/'run-suite-profile.py').read_bytes())
 if name=='control':
  # Timing control only: omit high-frequency Cordis debug events; never a regression result.
  obs=obs[:obs.index('  await at(cordis, 715,')]+obs[obs.index('  await at(hmr, 77,'):]
 put(d/'profile-disposals.mjs',obs.encode());put(d/'suite-profile.mjs',driver.encode());fn=m['capture'];fn.__globals__.update(HERE=d,DRIVER=d/'suite-profile.mjs')
 with tempfile.TemporaryDirectory(prefix='pair-'+name+'-',dir=R) as tmp:
  root=P(tmp);assert root.resolve()==root and root.parent==R and root.name.startswith('pair-'+name+'-')
  sp.run(['tar','--extract','--no-same-owner','--no-same-permissions','--keep-old-files','--directory',root,'--file',R/'rootfs.tar'],check=True)
  assert digest(root/ident['entry'].lstrip('/'))==ident['entrySha']
  with m['variant'](root,mode,d):result=fn(root,mode,d)
  life=[json.loads(line) for line in (d/'disposals.jsonl').read_text().splitlines()];rc=result['exit'];summary=dict(archive=ident['tarSha'],configuration=name,mode=mode,exit=rc,observer=digest(d/'profile-disposals.mjs'),elapsed=result['end']-result['start'],watchdog=any(x['kind']=='watchdog' for x in life),begun=sum(x['kind']=='begin' for x in life),completed=sum(x['kind']=='end' for x in life),roots=[x['duration'] for x in life if x['kind']=='release' and x['phase']=='end' and x['name']=='root'],pending=[len(x['ids']) for x in life if x['kind']=='pending'])
  if name!='control':summary['failed']=m['assess'](d,result,pins)['failed']
  else:summary['control_only']=True
  put(d/'measurement.json',summary);print(summary,flush=True)
  if summary['watchdog'] or summary.get('failed') or (mode=='pair' and rc!=0):sys.exit(1)
