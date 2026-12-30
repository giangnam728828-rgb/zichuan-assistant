from gate import *
import shutil,runpy
D=E/sys.argv[1];D.mkdir(); root=R/('sandbox-'+D.name);root.mkdir();pref=R/('prefix-'+D.name);patchdir=repo/'runtime/patches'; src=O/'repo/runtime/.work/arm64-v8a/dsh-prefix';v='0.2.2-rc.1';pins=json.loads((patchdir/'pins.json').read_bytes());paths={rel for item in pins['patches'].values() for rel in item.get(v,{})}
for rel in paths:
 if not (src/rel).is_file(): print('absent',rel);continue
 put(pref/rel,(src/rel).read_bytes())
cmd=['python3','-I','runtime/lib/rtbuild.py','patch-dsh','--target','android','--prefix',str(pref),'--patches',str(patchdir),'--dsh-version',v,'--target-report',str(D/'target.json')];r=sp.run(cmd,cwd=repo,capture_output=True);put(D/'patch.stdout',r.stdout);put(D/'patch.stderr',r.stderr);put(D/'patch.json',dict(cmd=cmd,exit=r.returncode));print(r.stdout[-600:],r.stderr);r.check_returncode()
sp.run(['tar','--extract','--no-same-owner','--no-same-permissions','--keep-old-files','--directory',root,'--file',O/'rootfs.tar'],check=True)
for n in pins['profileBuild']['patches']:
 for rel,pin in pins['patches'][n][v].items():
  p=root/'opt/dsh'/rel;assert p.resolve()==p and digest(p)==pin['before'] and digest(pref/rel)==pin['after'];p.write_bytes((pref/rel).read_bytes());assert digest(p)==pin['after'];put(D/'applied'/rel,p.read_bytes())
m=runpy.run_path(str(repo/'runtime/tests/run-suite-profile.py'))
for mode in sys.argv[2:]:
 sub=D/mode;sub.mkdir()
 with m['variant'](root,mode,sub):result=m['capture'](root,mode,sub)
 print(mode,result['exit'],result['timeout'],result['group_gone']);trace=[json.loads(x[6:]) for x in (sub/'stdout').read_text().splitlines() if x.startswith('TRACE ')];print([(e['type'],e.get('listeners'),e.get('message','')[:120]) for e in trace if e['type'] in ['boot.rejected','apply','closed','earlyExit','beforeExit','import.error']][:10]);print((sub/'stderr').read_text()[-530:]);
 if mode in ['positive','pair'] and not any(e['type']=='closed' for e in trace):break
