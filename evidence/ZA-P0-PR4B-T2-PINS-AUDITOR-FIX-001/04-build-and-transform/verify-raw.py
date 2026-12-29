"""Read-only Pins / unified diff / GNU tar auditor. Python >=3.11 stdlib. No extraction or code execution.
walk(stream, True, keep) reads the complete uncompressed stream. headers(blocks) walks
only original header records (including long names, link targets and the zero tail).
"""
import hashlib,tarfile,io,collections,json
from pathlib import PurePosixPath as PP
if not __debug__:raise SystemExit('Do not use -O')
sha=lambda x:hashlib.sha256(x).hexdigest()
def readexact(f,n):
 b=f.read(n);assert len(b)==n,'truncated archive';return b

def walk(stream,full,keep=()):
 offset=0;rows=[];seen=set();tot=0;captured={};blocks=bytearray();digest=hashlib.sha256();ext=collections.Counter();counts=collections.Counter()
 def get(n,isheader=False):
  nonlocal offset
  x=readexact(stream,n);offset+=n
  if full:digest.update(x)
  if isheader:blocks.extend(x)
  return x
 while True:
  start=offset;headpos=len(blocks);longname=longlink=None;h=get(512,True)
  if h==bytes(512):
   tail=stream.read();assert len(tail)>=512 and len(tail)%512==0 and not any(tail),'not all zero after end';blocks.extend(tail);offset+=len(tail)
   if full:digest.update(tail)
   break
  while True:
   info=tarfile.TarInfo.frombuf(h,'utf-8','surrogateescape')
   if info.type not in (tarfile.GNUTYPE_LONGNAME,tarfile.GNUTYPE_LONGLINK):break
   assert 0<info.size<1024*1024
   data=get((info.size+511)//512*512,True);assert not any(data[info.size:]);val=data[:info.size].rstrip(b'\0').decode('utf-8');assert '\0' not in val
   if info.type==tarfile.GNUTYPE_LONGNAME:assert longname is None;longname=val;ext['longname']+=1
   else:assert longlink is None;longlink=val;ext['longlink']+=1
   h=get(512,True)
  name=longname if longname is not None else info.name;link=longlink if longlink is not None else info.linkname
  if info.isdir():name=name.rstrip('/')
  assert name and not name.startswith('/') and '..' not in name.split('/') and str(PP(name))==name and name not in seen,name;seen.add(name)
  assert info.type in (b'0',b'\0',b'5',b'2') and info.size>=0,(name,info.type)
  kind='file' if info.isfile() else 'dir' if info.isdir() else 'symlink';counts[kind]+=1
  if kind!='file':assert info.size==0
  n=info.size;payload=offset;tot+=n;hs=hashlib.sha256();wanted=name in keep
  if wanted:assert kind=='file';captured[name]=bytearray()
  if full:
   while n:
    x=get(min(n,1024*1024));hs.update(x);n-=len(x)
    if wanted:captured[name].extend(x)
   padding=get((-info.size)%512);assert not any(padding)
  else:offset+=((n+511)//512)*512
  row={'seq':len(rows)+1,'path':name,'type':kind,'bytes':info.size,'offset':start,'data_offset':payload,'header_index_offset':headpos,'header_bytes':payload-start,'mode':info.mode,'link':link}
  if full:row['sha256']=hs.hexdigest() if kind=='file' else None
  rows.append(row)
 summary={'counts':dict(counts),'file_bytes':tot,'entries':len(rows),'tar_bytes':offset,'end_marker_offset':start,'zero_tail_bytes':offset-start,'extension_headers':dict(ext),'header_bytes':len(blocks),'headers_sha256':sha(blocks),'unique_paths':len(seen),'complete_zero_tail':True}
 if full:summary['tar_sha256']=digest.hexdigest()
 return rows,summary,bytes(blocks),{k:bytes(v) for k,v in captured.items()}

def headers(raw):return walk(io.BytesIO(raw),False)[:2]
def index_bytes(rows):return b''.join((json.dumps(x,ensure_ascii=False,separators=(',',':'))+'\n').encode() for x in rows)


# Offline verification of an already collected evidence directory/ZIP. Uses Python >=3.11 only.
# No subprocess, package import, code generation, network, build or product tests.
import base64,csv,json,re,sys,hashlib,zipfile,lzma,argparse,os
from pathlib import Path as P
assert sys.version_info>=(3,11)
from typing import NamedTuple


class PositionError(ValueError):
    """The declared hunk cannot be applied at exactly these two ranges."""


class Hunk(NamedTuple):
    line: int
    old_start: int
    old_count: int
    new_start: int
    new_count: int
    old: tuple[bytes, ...]
    new: tuple[bytes, ...]

    @property
    def old_index(self):
        return self.old_start - int(self.old_count != 0)

    @property
    def new_index(self):
        return self.new_start - int(self.new_count != 0)


HEADER = re.compile(rb'@@ -([0-9]+)(?:,([0-9]+))? \+([0-9]+)(?:,([0-9]+))? @@(?:[ \t].*)?')
MARKER = b'\\ No newline at end of file'


def metadata(row):
    return row.removesuffix(b'\n').removesuffix(b'\r')


def target(row, prefix):
    name = metadata(row).split(b'\t', 1)[0].removeprefix(prefix).decode('utf-8')
    if (not name.startswith('node_modules/') or name != PP(name).as_posix()
            or '..' in PP(name).parts or '\\' in name or '\0' in name or '\r' in name):
        raise ValueError(f'invalid patch path: {name!r}')
    return name


def parse_hunk(rows, i):
    line = i + 1
    match = HEADER.fullmatch(metadata(rows[i]))
    if not match:
        raise ValueError(f'bad hunk header at diff line {line}')
    a, x, b, y = match.groups()
    a, x, b, y = int(a), int(x or 1), int(b), int(y or 1)
    if (x and not a) or (y and not b) or not (x or y):
        raise ValueError(f'invalid range at diff line {line}')
    old, new = [], []
    i += 1
    while len(old) < x or len(new) < y:
        if i == len(rows):
            raise ValueError(f'truncated hunk at diff line {line}')
        body = rows[i]
        i += 1
        if body in (b'\n', b'\r\n'):  # rtbuild accepts stripped empty context
            body = b' ' + body
        tag, payload = body[:1], body[1:]
        if tag not in (b' ', b'-', b'+') or not payload.endswith(b'\n'):
            raise ValueError(f'invalid body or missing diff LF at line {i}')
        # The marker belongs to the immediately preceding line, even when
        # both counts have already been consumed. Strip just the diff LF.
        marked = i < len(rows) and metadata(rows[i]) == MARKER
        if marked:
            i += 1
            payload = payload[:-1]
            if not payload:
                raise ValueError(f'empty unterminated line at diff line {i}')
        for side, limit, skip in ((old, x, b'+'), (new, y, b'-')):
            if tag == skip:
                continue
            side.append(payload)
            if len(side) > limit or (marked and len(side) != limit):
                raise ValueError(f'count or EOF marker mismatch at diff line {i}')
    return Hunk(line, a, x, b, y, tuple(old), tuple(new)), i


def diff_parts(data):
    """Read plain unified diffs for pinned, existing node_modules files only."""
    rows = list(io.BytesIO(data))  # LF only; no Unicode line splitting
    blocks, seen = [], set()
    i = 0
    while i < len(rows):
        if rows[i].startswith(b'#') and not blocks:
            i += 1
            continue
        git_name = None
        if rows[i].startswith(b'diff --git '):
            parts = metadata(rows[i]).split(b' ')
            if len(parts) != 4:
                raise ValueError(f'bad git header at diff line {i+1}')
            git_name = target(parts[2], b'a/')
            if git_name != target(parts[3], b'b/'):
                raise ValueError('mismatched git paths')
            i += 1
            if i < len(rows) and re.fullmatch(rb'index [0-9a-f]+\.\.[0-9a-f]+(?: [0-7]{6})?', metadata(rows[i])):
                i += 1
        if i+1 >= len(rows) or not rows[i].startswith(b'--- ') or not rows[i+1].startswith(b'+++ '):
            raise ValueError(f'expected file headers at diff line {i+1}')
        name = target(rows[i][4:], b'a/')
        if name != target(rows[i+1][4:], b'b/') or git_name not in (None, name) or name in seen:
            raise ValueError(f'inconsistent or repeated file: {name}')
        seen.add(name)
        i += 2
        hunks = []
        while i < len(rows) and rows[i].startswith(b'@@'):
            h, i = parse_hunk(rows, i)
            hunks.append(h)
        if not hunks:
            raise ValueError(f'no hunks: {name}')
        blocks.append((name, hunks))
    if not blocks:
        raise ValueError('no file blocks')
    return blocks


def apply_strict(data, hunks, after_pin):
    """Positions refer to the input/output of this file in this patch.

    Nonempty ranges are 1-based; a zero-length range names the boundary
    AFTER start lines. Never relocate a hunk, even to a unique match.
    """
    original = list(io.BytesIO(data))
    output = []
    consumed = 0
    for h in hunks:
        at = h.old_index
        where = f'diff line {h.line} (-{h.old_start},{h.old_count} +{h.new_start},{h.new_count})'
        if at < consumed or at + h.old_count > len(original):
            raise PositionError(f'{where}: reversed, overlapping or out of bounds')
        output.extend(original[consumed:at])
        if h.new_index != len(output):  # includes all previous line deltas
            raise PositionError(f'{where}: new boundary must be {len(output)} (zero-based)')
        consumed = at + h.old_count
        if tuple(original[at:consumed]) != h.old:
            raise PositionError(f'{where}: old lines do not match declared position')
        if len(h.new) != h.new_count:
            raise ValueError(f'{where}: wrong new count')
        output.extend(h.new)
    output.extend(original[consumed:])
    result = b''.join(output)
    if list(io.BytesIO(result)) != output:
        raise ValueError('unterminated new line before EOF')
    if sha(result) != after_pin:
        raise ValueError('after pin mismatch')
    return result


def historical_observations(data, hunks, after_pin, first_id):
    """Measure rtbuild's unique matches, NOT a strict application path.

    Only called for the authenticated original corpus. Recheck measured
    spans against both immutable file states; never change a declaration.
    """
    original = list(io.BytesIO(data))
    rows = []
    state = data
    delta = byte_delta = consumed = 0
    for j, h in enumerate(hunks):
        left, right = b''.join(h.old), b''.join(h.new)
        if not left or state.count(left) != 1:
            raise ValueError(f'diff line {h.line}: historical match not unique')
        pos = state.index(left)
        new = state.count(b'\n', 0, pos)
        old = new - delta
        if (pos and state[pos-1] != 10) or old < consumed or tuple(original[old:old+h.old_count]) != h.old:
            raise ValueError(f'diff line {h.line}: historical match not an ordered original range')
        consumed = old + h.old_count
        same = old == h.old_index and new == h.new_index
        rows.append(dict(id=f'H{first_id+j:03}', diff_line=h.line,
                         old_start=h.old_start, old_count=h.old_count,
                         new_start=h.new_start, new_count=h.new_count,
                         actual_old=old+int(bool(h.old_count)), actual_new=new+int(bool(h.new_count)),
                         prior_delta=delta, old_byte=pos-byte_delta, new_byte=pos,
                         old_sha256=sha(left), new_sha256=sha(right),
                         strict='MATCH' if same else 'POSITION_MISMATCH'))
        state = state[:pos] + right + state[pos+len(left):]
        delta += h.new_count - h.old_count
        byte_delta += len(right) - len(left)
    final = list(io.BytesIO(state))
    for row, h in zip(rows, hunks, strict=True):
        at = row['actual_new'] - int(bool(h.new_count))
        if tuple(final[at:at+h.new_count]) != h.new:
            raise ValueError(f'diff line {h.line}: measured output range changed')
    if sha(state) != after_pin:
        raise ValueError('historical after pin mismatch')
    return state, rows


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument('evidence', type=P, help='original raw ZIP or extracted raw directory')
    args.add_argument('--rootfs', type=P, help='optional original rootfs XZ')
    args.add_argument('--diagnose', action='store_true',
                      help='measure every historical step; JSONL on stdout, strict mismatches still exit 1')
    arg = args.parse_args()

    def info(*items):
        print(*items, file=sys.stderr if arg.diagnose else sys.stdout)

    D=arg.evidence.resolve();Z=None if D.is_dir() else zipfile.ZipFile(D)
    if Z:
     assert Z.testzip() is None
     names=set(Z.namelist());assert len(names)==len(Z.infolist()) and all(not m.is_dir() for m in Z.infolist())
    else:
     names={p.relative_to(D).as_posix() for p in D.rglob('*') if p.is_file()};assert not any(p.is_symlink() for p in D.rglob('*'))
    assert all(not PP(n).is_absolute() and '..' not in PP(n).parts and PP(n).as_posix()==n and '\\' not in n for n in names)
    def raw(n):
     assert n in names,n
     return Z.read(n) if Z else (D/n).read_bytes()
    def distinct(pairs):
     d=dict(pairs);assert len(d)==len(pairs);return d
    def obj(n):return json.loads(raw(n),object_pairs_hook=distinct)
    def sums(n):
     pairs=[x.split('  ',1) for x in raw(n).decode().splitlines()];res={k:h for h,k in pairs};assert len(res)==len(pairs);return res
    assert sha(raw('SHA256SUMS.txt'))=='b15033d97a6fd4fec9dc3d77feeaaae4621bf0700156356c7dfb9c5317e08394'
    manifest=sums('SHA256SUMS.txt')
    assert set(manifest)==names-{'SHA256SUMS.txt'}
    for n,digest in manifest.items():assert sha(raw(n))==digest,n
    info('SHA256SUMS',len(manifest),'entries, package members',len(names))
    def as_csv(rows):
     s=io.StringIO(newline='');w=csv.DictWriter(s,fieldnames=list(rows[0]));w.writeheader();w.writerows(rows);return s.getvalue().encode('utf-8-sig')
    def as_json(o):return (json.dumps(o,indent=2,ensure_ascii=False)+'\n').encode()
    A='records/06-artifacts/';B='records/05-build-1/';V='0.2.2-rc.1';lockpath='runtime/locks/dsh-'+V+'/package-lock.json';art='opt/dsh/'
    assert sha(raw('previous/pins-evidence.json'))=='3a4f2ab1d742d10ae17e231f2bcc276b0e928e0c2040d70f114950180837ccc8'
    assert sha(raw('previous/pins-107.csv'))=='f656c102cd9c4efc08af8a3c2a05322b29497119afce2763f751873dd2e25632'
    previous=obj('previous/pins-evidence.json');old=previous['source_layer'];before_csv=list(csv.DictReader(io.StringIO(raw('previous/pins-107.csv').decode('utf-8-sig'))));targets=previous['targets'];assert len(targets)==len(before_csv)==107
    assert old['head']=='f567728ac489115953ed7f110d2c3c39caaea68f' and old['dsh']==V
    for n,r in obj('index/source-capture.json')['files'].items():assert sha(raw(n))==r['sha256'] and len(raw(n))==r['bytes'],n
    for name,h in old['evidence'].items():
     if 'records/'+name in names:assert sha(raw('records/'+name))==h,name
    src=sums('records/03-source/candidate/source.sha256');assert len(src)==8903
    for n in names:
     if n.startswith('runtime/'):assert sha(raw(n))==src[n],n
    assert sha(raw(lockpath))==old['lock_sha256']=='9809a7a64fd5d40df441a30fb4407c037802162d75e8a8e39dc0ef2569bec2ab'
    assert raw(lockpath)==raw('archive/support/opt/dsh/package-lock.json');lock=obj(lockpath)['packages']
    order=obj(B+'dsh-patches.json');t=obj(B+'dsh-patch-target.json');ps=obj('runtime/patches/pins.json');series=[x.strip() for x in raw('runtime/patches/series').decode().splitlines() if x.strip() and not x.lstrip().startswith('#')]
    abi=obj(A+'metadata/arm64-v8a/assets/runtime/manifest.review.json');rt=obj('archive/support/etc/dsh-app/runtime.json');assert rt==obj(A+'runtime.json');assert abi['dshVersion']==rt['dshVersion']==t['dshVersion']==t['inputs']['dshVersion']==V
    assert abi['runtimeVersion']==rt['runtimeVersion']==old['runtime'] and t['target']==t['inputs']['target']=='android';assert len(series)==len(set(series))==201
    assert [x for x in series if x in ps['targetSets']['android']]==order==t['selected']==abi['dshPatches']==rt['dshPatches'] and len(set(order))==len(order)==159
    assert sorted(set(series)-set(order))==t['excluded'] and {'runtime/patches/'+p for p in order}=={n for n in names if n.endswith('.diff')}
    assert sha(json.dumps(t['inputs'],sort_keys=True,separators=(',',':')).encode())==t['inputSha256']==old['android_inputs_sha256']
    assert t['inputs']['companionSha256']==sha(raw('runtime/session-deletion/core.mjs'))
    log=raw(B+'build.stderr').decode().splitlines();start=obj(B+'start.json');end=obj(B+'exit.json');assert int(raw(B+'build.code'))==end['exit']==0
    assert sha(raw(B+'build.stderr'))==end['stderr_sha256'] and sha(raw(B+'build.stdout'))==end['stdout_sha256']
    assert 'PRUNE_DEV_METADATA' not in start['env'] and start['cmd']==['runtime/build-runtime.sh','arm64-v8a'] and obj(B+'before.json')==obj(B+'after.json')
    sh=raw('runtime/build-runtime.sh').decode();py=raw('runtime/lib/rtbuild.py').decode();launcher=raw('records/historical-launcher.py.original').decode();assert 'sp.run(cmd,env=env,cwd=w' in launcher and "put(q/'start.json'" in launcher
    assert 'PRUNE_DEV_METADATA="${PRUNE_DEV_METADATA:-1}"' in sh and '[[ "$PRUNE_DEV_METADATA" == 1 ]] && prune=(--prune-dev-metadata)' in sh and '"${prune[@]}"' in sh and start['patcher'] in sh
    assert raw(A+'drop-rule.txt').decode().strip()==py[py.index('def dsh_drop_reason('):py.index('def pnpm_drop_reason(')].strip()
    assert '"/typescript/" not in "/" + rel and low.endswith((".d.ts"' in py and 'add_tree(args.dsh_prefix, "opt/dsh", "dsh", dsh_drop_reason)' in py and 'reason = drop_reason(rel, abi, args.prune_dev_metadata)' in py
    assert sha(raw('records/build-report.json'))==old['report_sha256'];build=obj('records/build-report.json');warnings=obj(A+'warnings.json');assert warnings==build['warnings']==previous['historical_risks']['elf_warnings'] and len(warnings)==23
    assert build['dropped']['dev-metadata']==79510109
    D1=raw('records/08-regression/t6/D1/stdout.log').decode().splitlines();assert [D1[21],D1[22]]==[x['raw'] for x in previous['historical_risks']['d1_warnings']]
    assert [json.loads(x[6:])['n'] for x in D1 if x.startswith('EVENT ') and json.loads(x[6:])['type']=='logger.warn']==[15,16]
    packages=obj('index/packages.json');assert len(packages)==88 and len(set(r['lock_key'] for r in packages))==88 and {p['npm_file'] for p in packages}=={n for n in names if n.startswith('npm/')}
    values={};bindings={};ids={}
    for pkg in packages:
     key=pkg['lock_key'];entry=lock[key];buf=raw(pkg['npm_file']);h=hashlib.sha512(buf);assert pkg['integrity']==entry['integrity']=='sha512-'+base64.b64encode(h.digest()).decode() and pkg['sha512']==h.hexdigest()
     assert pkg['bytes']==len(buf) and sha(buf)==pkg['sha256'];required=pkg['members'];seen=set();meta=0
     with tarfile.open(fileobj=io.BytesIO(buf),mode='r:gz') as tf:
      for member in tf:
       if member.name=='package/package.json':
        meta+=1;m=json.loads(tf.extractfile(member).read());assert m['name']==pkg['name']==key.removeprefix('node_modules/') and m['version']==entry['version']==pkg['version']
       if member.name not in required:continue
       assert member.isfile() and member.name not in seen;seen.add(member.name);r=required[member.name];path=r['path'];assert path not in values and member.name=='package/'+path[len(key)+1:] and path.startswith(key+'/')
       data=tf.extractfile(member).read();assert data==raw('original/'+path)==raw(r['raw_path']) and sha(data)==r['sha256'] and len(data)==r['bytes'] and member.offset_data==r['tar_offset'];values[path]=data;bindings[path]=(pkg,r,member.name);ids[path]=r['id']
     assert seen==set(required) and meta==1
    assert len(values)==len(set(ids.values()))==107 and set(values)=={r['path'] for r in targets}
    assert {'original/'+n for n in values}=={n for n in names if n.startswith('original/')};assert {'assembled/'+n for n in values}=={n for n in names if n.startswith('assembled/')}
    info('88 locked npm tarballs, 107 original and 107 assembly files checked')
    history = collections.defaultdict(list)
    steps, trace, mismatches = [], [], []
    bad_steps = hunk_count = 0
    for no, (name, tr) in enumerate(zip(order, t['inputs']['patches'], strict=True), 1):
        diff = raw('runtime/patches/' + name)
        assert tr['name'] == name and tr['sha256'] == sha(diff) and tr['pins'] == ps['patches'][name][V]
        blocks = diff_parts(diff)
        assert sorted(n for n, _ in blocks) == sorted(tr['pins'])
        for n, chunks in blocks:
            step = len(steps) + 1
            label = f'step {step} {name} {n}'
            source, pin = values[n], tr['pins'][n]
            before = sha(source)
            assert before == pin['before'], (label, 'before')

            # A strict failure never updates the strict chain. In diagnostic
            # mode start a *separate* strict check on each historical input.
            try:
                strict = apply_strict(source, chunks, pin['after'])
            except PositionError as e:
                if not arg.diagnose:
                    raise PositionError(f'{label}: {e}') from e
                strict = None
            # Preserve the original patcher's uniqueness gate in both modes.
            replay, rows = historical_observations(source, chunks, pin['after'], hunk_count + 1)
            failures = [r['id'] for r in rows if r['strict'] != 'MATCH']
            assert bool(failures) == (strict is None), label
            if strict is not None:
                assert strict == replay, label
            values[n] = replay if arg.diagnose else strict
            mismatches.extend(failures)
            bad_steps += bool(failures)
            hunk_count += len(rows)

            after = sha(values[n])
            assert after == pin['after'], (label, 'after')
            line = step + 7
            msg = f'{name}: patched {n} ({before[:12]} -> {after[:12]})'
            assert log[line - 1] == msg
            assert old['transitions'][step - 1] == dict(
                transition=step, patch_no=no, patch=name, path=n, pin_before=before,
                pin_after=after, hunks=len(chunks), stderr_line=line, stderr_record=msg,
                observed_before=before, observed_after=after, target_id=ids[n])
            edge = dict(step=step, id=ids[n], path=n, patch_no=no, patch=name,
                        patch_sha256=sha(diff), hunks=len(chunks), before_pin=pin['before'],
                        before_recomputed=before, after_pin=pin['after'], after_recomputed=after,
                        log_line=line, result='BYTE_CHAIN_MATCH')
            steps.append(edge)
            history[n].append(edge)
            if arg.diagnose:
                trace.append(dict(**edge, strict='FAIL' if failures else 'MATCH', positions=rows))
    assert len(steps) == len(old['transitions']) == 220 and sum(r['hunks'] for r in steps) == 555
    assert sum('.diff: patched ' in line for line in log) == 220
    assert set(history) == set(values) and all(raw('assembled/' + n) == v for n, v in values.items())
    info('159 selected Android diffs, 220 transitions, 555 hunks: recomputed end states byte-identical to assembly')
    # Structural proof: parse all original GNU tar headers, including extensions and tail. No filenames inferred from ID or suffix.
    index=raw('archive/paths.jsonl');scan=obj('archive/scan.json');assert sha(index)==scan['index_sha256'];headerdata=raw('archive/headers.gnu.bin');decoded,snapshot=headers(headerdata)
    assert all(scan[k]==v for k,v in snapshot.items());assert scan['archive_sha256']==build['archiveSha256']==abi['rootfsSha256']=='43d279dcee8a551d908fcb293c6c9b9cd57acf8b06e8f518e5e71b76d29aa7b1'
    assert scan['tar_sha256']==build['tarSha256']==abi['tarSha256']=='fbf7a4010e8cfcdfb772090c635421092ae8c9d2cbe7258ba327ae408418e5be' and scan['tar_bytes']==build['tarBytes']==2467297280
    assert snapshot['counts']==build['counts']=={'file':49268,'dir':7426,'symlink':2100} and snapshot['entries']==58794
    found={};freq=collections.Counter();lookup={art+n for n in values};anchors={n[len('archive/support/'):] for n in names if n.startswith('archive/support/')}
    for entry,line in zip(decoded,io.BytesIO(index),strict=True):
     record=json.loads(line);h=record.pop('sha256');assert record==entry;name=entry['path'];freq[name]+=1
     if entry['type']=='file':assert re.fullmatch('[a-f0-9]{64}',h)
     else:assert h is None
     if name in lookup or name in anchors:
      buf=raw(('archive/members/' if name in lookup else 'archive/support/')+name);assert h==sha(buf) and len(buf)==entry['bytes'] and entry['type']=='file';found[name]=dict(entry,sha256=h)
    assert anchors<=found.keys() and len(freq)==58794 and max(freq.values())==1
    assert {'archive/members/'+n for n in lookup&found.keys()}=={n for n in names if n.startswith('archive/members/')}
    info('Full header stream matches 58,794 path rows, offsets, modes, sizes, extended names, symlinks, and zero tail')
    if arg.rootfs:
     with arg.rootfs.open('rb') as f:assert hashlib.file_digest(f,'sha256').hexdigest()==scan['archive_sha256']
     with lzma.open(arg.rootfs,'rb') as f:full,measured,heads,payload=walk(f,True,lookup|anchors)
     assert heads==headerdata and index_bytes(full)==index and all(scan[k]==v for k,v in measured.items()) and set(payload)==set(found)
     for n,v in payload.items():assert v==raw(('archive/members/' if n in lookup else 'archive/support/')+n)
     info('Optional original compressed archive verified: all headers, payload hashes and selected raw bytes agree')
    else:info('No --rootfs: full XZ/TAR digest is not independently recomputed in this mode.')
    original_check=obj(A+'initial-discrepancy.json');assert original_check['exit']==1 and obj(A+'identity.json')['strict_all_pins']=='NOT_SATISFIED';final=obj(A+'final-pins.json');assert set(final)==set(values)
    allow={x['name'] for x in original_check['all_issues']};assert len(allow)==7
    result=[];absences=[]
    def asm(n):return raw(('assembled/' if n in values else 'assembly-support/')+n)
    for r,c in zip(targets,before_csv,strict=True):
     n=r['path'];path=art+n;pkg,orig,member=bindings[n];state=final[n];chain=history[n];last=chain[-1]['after_pin'];seg=[t['step'] for t in chain];v=values[n]
     assert c['id']==r['id']==orig['id'] and c['full_path']==r['archive_path']=='/'+path and c['source_before_sha256']==orig['sha256']==r['initial_sha256']
     assert c['assembled_sha256']==r['assembly_sha256']==state['pin']==state['assembled']==last==sha(v) and c['last_patch']==state['last_patch']==chain[-1]['patch']
     assert c['transition_ids']==';'.join(map(str,seg)) and seg==r['transitions'] and c['artifact_status']==r['artifact_status']
     archsha=None;payload_size=None;offs=None;seq=None;bytes_path=None
     if n in allow:
      assert not freq[path] and r['artifact_status']=='EXPECTED_PRUNED' and n.endswith('.d.ts') and '/typescript/' not in '/'+n and state['drop_reason']=='dev-metadata' and state['tar'] is None and state['actual'] is None
      e=r['type_evidence'];p=e['package_json'];js=e['runtime_js'].removeprefix('/opt/dsh/');assert asm(p)==raw('archive/support/opt/dsh/'+p) and sha(asm(p))==e['package_json_sha256'];meta=json.loads(asm(p));exp=meta['exports'][e['exports_key']];assert exp['types']==e['types'] and exp['default']==e['default'] and exp['default'].endswith('.js');assert js==str(PP(p).parent/exp['default'])
      assert found[art+js]['sha256']==sha(asm(js))==e['js_sha256'];ref=e['via_types_index'];assert str(PP(p).parent/exp['types'])==(ref['file'] if ref else n)
      for d in (e['declaration'],ref):
       if not d: continue
       text=asm(d['file']);assert sha(text)==d['sha256'] and text.decode().splitlines()[d['line']-1].strip()==d['text']
      assert e['declaration']['file']==n and not path in found
      absences.append(dict(id=r['id'],tar_path=path,archive_occurrences=freq[path],headers_checked=scan['entries'],assembly_path='assembled/'+n,assembly_bytes=len(v),assembly_sha256=last,classification_from_previous=r['artifact_status'],environment_key_present=False,derived_effective_value='1',drop_reason='dev-metadata',declaration_proof=e,retained_entry_path=art+js,retained_entry_sha256=sha(asm(js))))
     else:
      assert freq[path]==1 and r['artifact_status']=='MATCH';archsha=found[path]['sha256'];offs=found[path]['data_offset'];seq=found[path]['seq'];payload_size=found[path]['bytes'];bytes_path='archive/members/'+path
      assert raw(bytes_path)==v and archsha==state['actual']==state['tar']==r['tar_sha256']==last and state['drop_reason'] is None
     assert freq[path]==r['tar_occurrences']==int(c['tar_occurrences']) and archsha==r['tar_sha256'] and offs==r['tar_offset']
     result.append(dict(id=r['id'],full_path='/'+path,package=pkg['name'],version=pkg['version'],lock_key=pkg['lock_key'],integrity=pkg['integrity'],tarball=pkg['npm_file'],tarball_sha256=pkg['sha256'],npm_member=member,npm_bytes=orig['bytes'],npm_sha256=orig['sha256'],original_file=orig['raw_path'],assembled_file='assembled/'+n,assembled_bytes=len(v),assembled_sha256=last,steps=seg,archive_path=path,occurrences=freq[path],archive_bytes=payload_size,archive_sha256=archsha,archive_file=bytes_path,archive_data_offset=offs,index_line=seq,observed='BYTE_IDENTICAL' if archsha else 'ABSENT_IN_FULL_SCAN',drop_reason=state['drop_reason'],previous_classification=r['artifact_status']))
    assert len(absences)==7 and sorted(x['tar_path'] for x in absences)==scan['absent'];assert sum(x['occurrences'] for x in result)==100
    output={'index/targets-107.json':as_json(result),'index/transitions-220.csv':as_csv(steps),'index/absent-7.json':as_json(absences)}
    for n,payload in output.items():assert payload==raw(n),n
    info('Evidence cross-check: 100 exact archive payloads, 7 absent with type and build-rule evidence. Historical strict exit 1 retained. No acceptance decision.')
    p041 = next(r for r in absences if r['id']=='P041')
    entry = p041['retained_entry_path']
    assert 'archive/members/'+entry not in names
    support = raw('archive/support/'+entry)
    assert support == raw('assembly-support/'+entry.removeprefix(art)) and sha(support)==p041['retained_entry_sha256']
    info('P041 EXPECTED_PRUNED; retained JS archive/members=UNAVAILABLE; archive/support and assembly-support:',len(support),'bytes each',sha(support))
    info('Historical strict pins: exit 1 / NOT_SATISFIED; retained warnings: ELF 23, D1 HMR 2 (15,16)')
    info('Recomputed byte-identical indexes:', {n:sha(data) for n,data in output.items()})
    if arg.diagnose:
        assert len(trace) == 220 and hunk_count == 555
        for row in trace:
            print(json.dumps(row, separators=(',', ':')))
        info(f'DIAGNOSTIC: historical byte replay 220/220; strict per-input matches '
             f'{len(trace)-bad_steps}/{len(trace)} steps, {hunk_count-len(mismatches)}/{hunk_count} hunks')
        if mismatches:
            info('STRICT FAIL:', len(mismatches), 'position mismatches across', bad_steps,
                 'steps:', ','.join(mismatches))
            return 1
    info('STRICT positions and pinned bytes agree')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except PositionError as e:
        sys.exit(f'STRICT FAIL: {e}')
