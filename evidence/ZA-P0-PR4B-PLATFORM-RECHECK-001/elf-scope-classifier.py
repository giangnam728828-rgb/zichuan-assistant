#!/usr/bin/env python3
"""Rescan all ELF magic, reproduce Run 52651078366, then classify without changing any raw verdict."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import posixpath
import re
import struct
import subprocess
import tarfile
import tempfile

# Digests of original evidence, not values supplied by the build under test.
PINS = {
    'tar': '21e7e54157136e398c43495691246a8cb8a8c1e06944ec656378ad654811c9f3',
    'report': 'bf5e5d67067674b991f8e876b666ac84639d43100671670d60818afdf83dd40a',
    'manifest': '097eb7a59f9e547dab36be2b2241f0920686489287f20b9db1b0e3e68e7ca199',
    'jni': '62726394020645cf8637073ab923cdae25f380c46ccdb157aa0e489876d22cb2',
    'raw': 'c102099336c1406ca1c295cc4d6f363893ceae863e120341f2710e5ceca9e73e',
}
GO = 'usr/share/go-1.22/src/'
JNI = {'libproot.so', 'libproot-loader.so', 'libtalloc.so', 'libandroid-shmem.so'}
JNI_DIR = 'arm64-v8a/jniLibs/arm64-v8a/'
NA = 'NOT_APPLICABLE_NO_PT_LOAD'


def sha(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def save(path, data):
    path.write_text(json.dumps(data, indent=2) + '\n')


def evidence(archive, name, text):
    # Bind each citation to source bytes in the very same Runtime TAR.
    name = GO + name
    with archive.extractfile(name) as f:
        data = f.read()
    for number, line in enumerate(data.decode().splitlines(), 1):
        if text in line:
            return dict(path=name, sha256=hashlib.sha256(data).hexdigest(), line=number, quote=line.strip())
    raise ValueError(f'no supporting reference to {text} in {name}')


def go_purpose(archive, row):
    file = row['path']
    name = file.removeprefix(GO)
    mt = archive.getmember(file)
    info = dict(mode=oct(mt.mode), references=[])
    refs = info['references']
    if name == file or not mt.isfile():
        raise ValueError('not an identified Go source file')
    rel = row['elfType'] == 'ET_REL' and row['ptLoadCount'] == 0
    loaded = row['elfType'] in ('ET_EXEC', 'ET_DYN') and row['ptLoadCount'] > 0
    if rel and name.endswith('.syso'):
        refs.append(evidence(archive, 'go/build/build.go', '.syso system object files to add to archive'))
        if re.fullmatch(r'crypto/internal/boring/syso/goboringcrypto_linux_(amd64|arm64)\.syso', name):
            refs.append(evidence(archive, 'crypto/internal/boring/syso/syso.go', 'GOEXPERIMENT=boringcrypto'))
            refs.append(evidence(archive, 'crypto/internal/boring/boring.go', '!android'))
            purpose = 'BoringCrypto experiment link input'
        elif re.fullmatch(r'runtime/race/internal/amd64v[13]/race_(linux|freebsd|netbsd|openbsd)\.syso', name):
            refs.append(evidence(archive, str(Path(name).with_name('doc.go')), 'race detector .syso'))
            purpose = 'GOAMD64-specific race detector link input'
        elif re.fullmatch(r'runtime/race/race_linux_(arm64|ppc64le|s390x)\.syso', name):
            refs.append(evidence(archive, 'runtime/race/race.go', 'race_GOOS_GOARCH.syso'))
            purpose = 'Go -race link input'
        else:
            raise ValueError('unknown syso purpose')
        info.update(purpose=purpose, basis='Relocatable archive input, not a load image')
        return 'GO_LINK_INPUT_ET_REL', info
    match = re.fullmatch(r'(debug/(?:dwarf|elf))/testdata/([^/]+)', name)
    if match and (rel or loaded):
        pkg, filename = match.groups()
        for test in ('entry', 'line', 'type') if pkg == 'debug/dwarf' else ('file', 'symbols'):
            try:
                refs.append(evidence(archive, f'{pkg}/{test}_test.go', f'"testdata/{filename}"'))
                break
            except ValueError:
                continue
        if not refs:
            raise ValueError('testdata path without a matching unit-test literal')
        info.update(purpose=pkg + ' reader test fixture', basis='Exact input name in same-package Go unit test')
    elif loaded and re.fullmatch(r'runtime/pprof/testdata/test(32|64)(be)?', name):
        refs.append(evidence(archive, 'runtime/pprof/testdata/README', '-o ' + Path(name).name + ' empty.o'))
        refs.append(evidence(archive, 'runtime/pprof/testdata/README', '.global _start'))
        info.update(purpose='pprof build-ID fixture', basis='Empty assembly linked for --build-id by adjacent recipe')
    else:
        raise ValueError('no supported proof of non-runtime purpose')
    return ('GO_FIXTURE_WITH_PT_LOAD' if loaded else 'GO_FIXTURE_ET_REL'), info


def report_match(r, item):
    return all(item.get(k) == v and k in item for k, v in {
        'bytes': r['bytes'], 'class': 64, 'e_machine': r.get('e_machine'), 'machine': 'aarch64',
        'type': r['elfType'].removeprefix('ET_'), 'minLoadAlign': r['minPAlign'], 'path': r['path']
    }.items()) and r['elfClass'] == 'ELF64' and r['e_machine'] == 183


def load_ok(r):
    return (r['status'] == 'STATIC_PASS' and not r['errors'] and r['elfType'] in ('ET_EXEC', 'ET_DYN')
            and r['machine'] == r['readelfMachine'] == 'AArch64' and r['elfClass'] == 'ELF64'
            and r['e_machine'] == 183 and r['ptLoadCount'] == len(r['p_align']) > 0
            and all(align >= 16384 for align in r['p_align']))


def classify(tar, catalog, report, libs, supplied, out, issues, verified):
    build = {r['path']: r for r in report['elf']}
    actual = Counter(r['path'] for r in catalog)
    duplicates = sorted(k for k, n in actual.items() if n > 1)
    root = {r['path'] for r in catalog if r['scope'] == 'rootfs'}
    jni = {r['path'] for r in catalog if r['scope'] == 'android-jni'}
    mismatch, unclassified, rows, extra = [], [], [], []
    with tarfile.open(tar, 'r:') as archive, (out / 'classified.jsonl').open('x') as stream:
        for index, r in enumerate(catalog, 1):
            path = r['path']
            row = dict(r, rawLine=index, classification='UNCLASSIFIED', loadVerdict='FAIL')
            try:
                if r['scope'] == 'android-jni':
                    key = Path(path).name
                    info = libs[key]
                    match = (key in JNI and JNI_DIR + key == path and supplied[key] == info
                             and info['sha256'] == r['sha256'] and info['bytes'] == r['bytes']
                             and info['machine'] == 'aarch64' and info['type'] == r['elfType'][3:]
                             and info['minLoadAlign'] == r['minPAlign'])
                    row.update(classification='ANDROID_JNI', buildMatch=match, expectedSha256=info['sha256'],
                               loadVerdict='PASS' if match and load_ok(r) else 'FAIL')
                elif path in build:
                    match = report_match(r, build[path])
                    row.update(buildMatch=match)
                    if not match:
                        mismatch.append(path)
                    if r['elfType'] == 'ET_REL' and r['ptLoadCount'] == 0:
                        if not match or r['errors'] != ['no PT_LOAD: alignment indeterminate']:
                            raise ValueError('unexpected ET_REL metadata/diagnostics')
                        row.update(classification=NA, loadVerdict=NA)
                    else:
                        row.update(classification='TARGET_LOADABLE', loadVerdict='PASS' if match and load_ok(r) else 'FAIL')
                else:
                    group, proof = go_purpose(archive, r)
                    row.update(classification=group, proof=proof,
                               loadVerdict=NA if r['ptLoadCount'] == 0 else 'NOT_RUNTIME_TARGET')
            except Exception as ex:
                row['classificationError'] = repr(ex)
            if row['classification'] == 'UNCLASSIFIED':
                unclassified.append(path)
            if r['scope'] == 'rootfs' and path not in build:
                extra.append(row)
            rows.append(row)
            print(json.dumps(row), file=stream)
    counts = Counter(r['classification'] for r in rows)
    save(out / 'go-additional.json', extra)
    save(out / 'jni.json', [r for r in rows if r['scope'] == 'android-jni'])
    save(out / 'reconcile.json', dict(duplicates=duplicates, missing=sorted(set(build)-root),
         extra=sorted(root-set(build)), mismatches=mismatch, unclassified=unclassified,
         originalReportRows=len(report['elf']), distinctReportPaths=len(build), pinned=PINS, actual=verified))
    with (out / 'elf.sha256').open('x') as f:
        for row in rows:
            print(row['sha256'], '', row['path'], file=f)
    failed = [r['path'] for r in rows if r['loadVerdict'] == 'FAIL']
    anchored = verified == PINS
    targets_ok = (anchored and counts['TARGET_LOADABLE'] == 1148 and counts[NA] == 23 and not mismatch
                  and not (set(build)-root) and not any(p in build for p in failed))
    jni_ok = (anchored and jni == {JNI_DIR+n for n in JNI} and set(libs) == set(supplied) == JNI
              and counts['ANDROID_JNI'] == 4 and not any(p in jni for p in failed))
    full = (anchored and not issues and not duplicates and not unclassified and not failed and targets_ok and jni_ok
            and len(build) == len(report['elf']) == 1171 and len(root) == 1223 and len(catalog) == 1227
            and len(extra) == len(root-set(build)) == 52 and sum(r['status']=='FAIL' for r in rows) == 75)
    def verdict(ok):
        return 'PASS' if ok else 'FAIL'
    return dict(T2_TARGET_LOADABLE_ELF_16K=verdict(targets_ok), T2_JNI_ELF_16K=verdict(jni_ok),
                T2_FULL_INVENTORY_RECONCILE=verdict(full), checked=len(rows), rootfsELF=len(root), jni=len(jni),
                classifications=dict(counts), reportMatched=sum(r.get('buildMatch', False) for r in rows if r['path'] in build),
                rawFailures=sum(r['status']=='FAIL' for r in rows), rawIdentical=verified['raw']==PINS['raw'],
                issues=issues, failures=failed, unclassified=unclassified)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('tar', 'abi', 'jnilibs', 'output'):
        parser.add_argument(key, type=Path)
    args = parser.parse_args()
    e, abi, tar = args.output, args.abi, args.tar
    e.mkdir(parents=True, exist_ok=False)
    files = dict(tar=tar, report=abi/'build-report.json', manifest=abi/'assets/runtime/manifest.json', jni=args.jnilibs)
    report = json.loads(files['report'].read_bytes())
    manifest = json.loads(files['manifest'].read_bytes())
    supplied = json.loads(args.jnilibs.read_bytes())
    catalog, errors, links, rootpaths, jni, regular, members = [], [], {}, set(), {}, 0, 0
    # Run 52651078366 scanner: same discovery, independent binary vs readelf decoding,
    # field order, errors and STATIC_PASS/FAIL. Bind all bytes to the old JSONL.
    expected={x['path'] for x in report.get('elf',[])}
    raw=(e/'readelf.txt').open('w'); table=(e/'elf.jsonl').open('w')
    def inspect(scope,name,b):
        row=dict(scope=scope,path=name,bytes=len(b),sha256=hashlib.sha256(b).hexdigest(),machine=None,
                 elfClass=None,elfType=None,ptLoadCount=None,p_align=[],minPAlign=None,meets16384=False,errors=[])
        issues=row['errors']; loads=[]
        try:
            with tempfile.NamedTemporaryFile() as tmp:
                tmp.write(b); tmp.flush()
                res=subprocess.run(['readelf','-W','-h','-l',tmp.name],capture_output=True,text=True,errors='replace')
            raw.write(f'\n### {scope}:{name} (exit {res.returncode})\n'+res.stdout+res.stderr)
            if res.returncode or res.stderr: issues.append('readelf diagnostic: '+res.stderr.strip())
            if b[:4]!=b'\x7fELF' or b[4] not in (1,2) or b[5] not in (1,2) or b[6]!=1:
                raise ValueError('unrecognized or corrupt ELF identification')
            bits=32 if b[4]==1 else 64; endian='<' if b[5]==1 else '>'
            h=struct.Struct(endian+('HHIQQQIHHHHHH' if bits==64 else 'HHIIIIIHHHHHH'))
            ph=struct.Struct(endian+('IIQQQQQQ' if bits==64 else 'IIIIIIII'))
            typ,machine,ver,_,off,shoff,_,ehsize,entsize,count,shsize,shnum,_=h.unpack_from(b,16)
            row.update(elfClass='ELF'+str(bits),e_machine=machine,machine='AArch64' if machine==183 else 'EM_'+str(machine),
                       elfType={1:'ET_REL',2:'ET_EXEC',3:'ET_DYN',4:'ET_CORE'}.get(typ,str(typ)))
            if (bits,machine,endian)!=(64,183,'<'): issues.append('expected little-endian ELF64 AArch64')
            if ver!=1 or ehsize!=h.size+16 or shoff+shnum*shsize>len(b): raise ValueError('invalid ELF header/section bounds')
            if count and (count==65535 or not off or entsize!=ph.size or off+count*entsize>len(b)):
                raise ValueError('unresolved or invalid program header table')
            for i in range(count):
                fields=ph.unpack_from(b,off+i*entsize)
                if fields[0]!=1: continue
                if bits==64: _,_,at,va,_,size,mem,align=fields
                else: _,at,va,_,size,mem,_,align=fields
                loads.append(dict(index=i,offset=at,vaddr=va,filesz=size,memsz=mem,p_align=align))
                if at+size>len(b) or size>mem: issues.append(f'LOAD {i}: invalid file bounds')
                if align<16384 or align&(align-1) or (va-at)%align: issues.append(f'LOAD {i}: invalid alignment {align}')
            aligns=[z['p_align'] for z in loads]
            row.update(ptLoadCount=len(loads),p_align=aligns,minPAlign=min(aligns,default=None))
            if not aligns: issues.append('no PT_LOAD: alignment indeterminate')
            decoded=[int(line.split()[-1],0) for line in res.stdout.splitlines() if line.strip().startswith('LOAD ')]
            if decoded!=aligns: issues.append('readelf and independent parser disagree')
            arch=re.search(r'^\s*Machine:\s*(.+)$',res.stdout,re.M)
            row['readelfMachine']=arch.group(1) if arch else None
            if not arch: issues.append('readelf did not resolve machine')
            row['meets16384']=bool(aligns) and min(aligns)>=16384
            row['identifiedByBuildReport']=name in expected if scope=='rootfs' else None
        except Exception as ex: issues.append(repr(ex))
        row.update(segments=loads,status='FAIL' if issues else 'STATIC_PASS')
        catalog.append(row); print(json.dumps(row),file=table,flush=True)
        return row
    try:
        with tarfile.open(tar,'r:') as archive:
            for item in archive:
                members+=1; name=item.name.removeprefix('./')
                if item.issym():
                    links[name]=posixpath.normpath(posixpath.join(posixpath.dirname(name),item.linkname)).lstrip('/')
                    continue
                if not (item.isfile() or item.islnk()): continue
                regular+=1
                try:
                    with archive.extractfile(item) as f:
                        magic=f.read(4)
                        if magic!=b'\x7fELF' and name not in expected: continue
                        b=magic+f.read()
                    if name in rootpaths: errors.append('duplicate '+name)
                    rootpaths.add(name); inspect('rootfs',name,b)
                except Exception as ex: errors.append(f'{name}: {ex!r}')
    except Exception as ex: errors.append(repr(ex))
    rawlinks=[]
    for path,target in sorted(links.items()):
        seen=set()
        while target in links and target not in seen:
            seen.add(target); target=links[target]
        rawlinks.append(dict(path=path,target=links[path],resolved=target,elfAlias=target in rootpaths))
    (e/'symlinks.json').write_text(json.dumps(rawlinks,indent=2)+'\n')
    if not rootpaths or regular!=report.get('counts',{}).get('file') or len(links)!=report.get('counts',{}).get('symlink'):
        errors.append('rootfs inventory missing or incomplete')
    delta=dict(missing=sorted(expected-rootpaths),additional=sorted(rootpaths-expected))
    (e/'build-report-delta.json').write_text(json.dumps(delta,indent=2)+'\n')
    libs=manifest.get('jniLibs',{})
    required={'libproot.so','libproot-loader.so','libtalloc.so','libandroid-shmem.so'}
    if not required.issubset(libs): errors.append('manifest missing required JNI')
    def library(src,key):
        try:
            data=src.read_bytes(); r=inspect('android-jni',key,data)
            jni[key]=r['sha256']
        except Exception as ex: errors.append(f'{key}: {ex!r}')
    for src in sorted(abi.parent.rglob('*.so')):
        library(src,str(src.relative_to(abi.parent)))
    for src in subprocess.check_output(['git','ls-files','-z','--','*.so','*.aar','*.apk','*.aab']).decode().split('\0'):
        if not src: continue
        if src.endswith('.so'): library(Path(src),'source/'+src)
        else: errors.append('additional container requires inspection: '+src)
    for name,info in libs.items():
        if jni.get('arm64-v8a/jniLibs/arm64-v8a/'+name)!=info['sha256']: errors.append('missing or mismatched JNI: '+name)
    raw.close(); table.close()
    failed=[r for r in catalog if r['status']=='FAIL']
    files['raw'] = e / 'elf.jsonl'
    verified = {k: sha(p) for k, p in files.items()}
    errors.extend('pinned digest differs: ' + k for k, value in verified.items() if value != PINS[k])
    result = classify(tar, catalog, report, libs, supplied, e, errors, verified)
    result.update(tarMembers=members, regular=regular, symlinks=len(links))
    save(e / 'result.json', result)
    print(json.dumps(result, indent=2))
    return int(result['T2_FULL_INVENTORY_RECONCILE'] != 'PASS')


if __name__ == '__main__':
    raise SystemExit(main())
