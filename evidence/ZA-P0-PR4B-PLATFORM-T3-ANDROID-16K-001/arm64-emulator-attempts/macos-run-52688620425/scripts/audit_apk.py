#!/usr/bin/env python3
"""Audit the exact final APK for ELF PT_LOAD alignment, GNU_RELRO, ZIP align, signing."""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess

p = argparse.ArgumentParser()
p.add_argument('--apk', required=True)
p.add_argument('--abi', required=True)
p.add_argument('--evidence', required=True)
p.add_argument('--ndk', required=True)
args = p.parse_args()

apk = Path(args.apk).resolve()
ev = Path(args.evidence)
bdir, sdir = ev / 'build', ev / 'static'
bdir.mkdir(parents=True, exist_ok=True)
sdir.mkdir(parents=True, exist_ok=True)
work = Path(os.environ.get('RUNNER_TEMP', '/tmp')) / f'apk-audit-{args.abi}'
if work.exists():
    shutil.rmtree(work)
work.mkdir(parents=True)

import shutil as _shutil
_shutil.rmtree(work, ignore_errors=True)
work.mkdir(parents=True, exist_ok=True)
subprocess.run(['unzip', '-oq', str(apk), '-d', str(work)], check=True, stdin=subprocess.DEVNULL)
zlist = subprocess.run(['unzip', '-Z1', str(apk)], capture_output=True, text=True, check=True)
(sdir / 'apk-zip-listing.txt').write_text(zlist.stdout)
all_libs = sorted(n for n in zlist.stdout.splitlines() if n.startswith('lib/') and n.endswith('.so'))
target_libs = [n for n in all_libs if n.startswith(f'lib/{args.abi}/')]

sha = hashlib.sha256(apk.read_bytes()).hexdigest()
size = apk.stat().st_size
(bdir / 'APK_SHA256.txt').write_text(f'{sha}  {apk.name}\n')

# Tool discovery
llvm_readelf = Path(args.ndk) / 'bin/llvm-readelf'
llvm_objdump = Path(args.ndk) / 'bin/llvm-objdump'
bt_candidates = sorted(Path(os.environ['ANDROID_HOME'], 'build-tools').glob('*/zipalign'), key=lambda x: str(x.parent), reverse=True)
zipalign = bt_candidates[0]
apksigner = zipalign.parent / 'apksigner'
aapt2 = zipalign.parent / 'aapt2'

PT_LOAD = 1
PT_GNU_RELRO = 0x6474E552
EM_NAMES = {183: 'AArch64', 62: 'x86-64', 40: 'ARM'}


def sha_file(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for b in iter(lambda: f.read(1024 * 1024), b''):
            h.update(b)
    return h.hexdigest()


def parse_elf(path):
    data = path.read_bytes()
    if data[:4] != b'\x7fELF':
        return None
    ei_class = data[4]
    ei_data = data[5]
    endian = '<' if ei_data == 1 else '>'
    if ei_class == 2:
        hdr = struct.unpack_from(endian + '16sHHIQQQIHHHHHH', data, 0)
        # e_ident(0) type(1) machine(2) version(3) entry(4) phoff(5) shoff(6) flags(7) ehsize(8) phentsize(9) phnum(10)
        e_type, e_machine, e_phoff, e_phentsize, e_phnum = hdr[1], hdr[2], hdr[5], hdr[9], hdr[10]
        ph_fmt = endian + 'IIQQQQQQ'
        elf_class = 'ELF64'
    else:
        hdr = struct.unpack_from(endian + '16sHHIIIIIHHHHHH', data, 0)
        e_type, e_machine, e_phoff, e_phentsize, e_phnum = hdr[1], hdr[2], hdr[5], hdr[9], hdr[10]
        ph_fmt = endian + 'IIIIIIII'
        elf_class = 'ELF32'
    loads, relros = [], []
    for i in range(e_phnum):
        vals = struct.unpack_from(ph_fmt, data, e_phoff + i * e_phentsize)
        if elf_class == 'ELF64':
            p_type, p_flags, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, p_align = vals
        else:
            p_type, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, p_flags, p_align = vals
        row = dict(type=p_type, flags=p_flags, offset=p_offset, vaddr=p_vaddr, memsz=p_memsz, filesz=p_filesz, align=p_align)
        if p_type == PT_LOAD:
            loads.append(row)
        elif p_type == PT_GNU_RELRO:
            relros.append(row)
    return dict(elf_class=elf_class, e_machine=e_machine, machine=EM_NAMES.get(e_machine, str(e_machine)), loads=loads, relros=relros)


fields = [
    'entry', 'abi_dir', 'is_target_abi', 'bytes', 'sha256', 'elf_class', 'machine',
    'pt_load_count', 'p_align_hex', 'p_align_dec', 'elf_align_result',
    'gnu_relro_present', 'gnu_relro_vaddr', 'gnu_relro_memsz', 'relro_end_mod_0x4000',
    'containing_rw_load_vaddr', 'containing_rw_load_memsz', 'relro_rule', 'relro_result',
    'overall_result', 'notes',
]
rows = []
raw_sections = []
for entry in all_libs:
    fp = work / entry
    abi_dir = entry.split('/')[1]
    is_target = abi_dir == args.abi
    info = parse_elf(fp)
    note = ''
    if not is_target:
        note = f'Non-target ABI directory lib/{abi_dir}/ present in final APK; inspected and recorded, not silently dropped.'
    if info is None:
        row = {k: '' for k in fields}
        row.update(entry=entry, abi_dir=abi_dir, is_target_abi=str(is_target), bytes=fp.stat().st_size,
                   sha256=sha_file(fp), elf_align_result='FAIL', relro_result='NOT_RUN', overall_result='FAIL', notes='not ELF')
        rows.append(row)
        continue
    aligns = [l['align'] for l in info['loads']]
    # Official rule: all LOAD p_align >= 0x4000 (and congruence sanity check).
    bad_loads = [l for l in info['loads'] if l['align'] < 0x4000 or (l['align'] and (l['vaddr'] - l['offset']) % l['align'] != 0)]
    elf_ok = bool(info['loads']) and not bad_loads
    relro_ok = True
    rule = ''
    c_vaddr = c_memsz = ''
    if not info['relros']:
        rule = 'NO_GNU_RELRO'
        r_vaddr = r_memsz = ''
        r_end_mod = ''
    else:
        r = info['relros'][0]
        r_vaddr, r_memsz = r['vaddr'], r['memsz']
        r_end = r_vaddr + r_memsz
        r_end_mod = r_end % 0x4000
        if r_end % 0x4000 == 0:
            rule = 'RELRO_END_16K_ALIGNED'
            relro_ok = True
        else:
            containing = [l for l in info['loads'] if l['vaddr'] <= r_vaddr and r_end <= l['vaddr'] + l['memsz']]
            if containing:
                l = containing[0]
                c_vaddr, c_memsz = l['vaddr'], l['memsz']
                if (l['flags'] & 2) and l['vaddr'] + l['memsz'] == r_end:
                    rule = 'NO_WRITABLE_DATA_AFTER_RELRO_IN_SAME_LOAD'
                    relro_ok = True
                else:
                    rule = 'WRITABLE_TAIL_SHARES_16K_PAGE_WITH_UNALIGNED_RELRO_END'
                    relro_ok = False
            else:
                rule = 'RELRO_NOT_CONTAINED_IN_SINGLE_LOAD_UNALIGNED_END'
                relro_ok = False
    overall = 'PASS' if (elf_ok and relro_ok) else 'FAIL'
    row = dict(
        entry=entry, abi_dir=abi_dir, is_target_abi=str(is_target).lower(), bytes=fp.stat().st_size,
        sha256=sha_file(fp), elf_class=info['elf_class'], machine=info['machine'],
        pt_load_count=len(info['loads']), p_align_hex=';'.join(hex(a) for a in aligns),
        p_align_dec=';'.join(str(a) for a in aligns),
        elf_align_result='PASS' if elf_ok else 'FAIL',
        gnu_relro_present=str(bool(info['relros'])).lower(), gnu_relro_vaddr=r_vaddr, gnu_relro_memsz=r_memsz,
        relro_end_mod_0x4000=r_end_mod, containing_rw_load_vaddr=c_vaddr, containing_rw_load_memsz=c_memsz,
        relro_rule=rule, relro_result='PASS' if relro_ok else 'FAIL', overall_result=overall, notes=note,
    )
    rows.append(row)
    if is_target:
        re_out = subprocess.run([str(llvm_readelf), '-W', '-l', str(fp)], capture_output=True, text=True)
        od_out = subprocess.run([str(llvm_objdump), '-p', str(fp)], capture_output=True, text=True)
        load_od = [ln for ln in od_out.stdout.splitlines() if 'LOAD' in ln]
        nload_re = sum(1 for ln in re_out.stdout.splitlines() if ln.strip().startswith('LOAD '))
        if nload_re != len(info['loads']):
            raise RuntimeError(f'ELF PT_LOAD parser mismatch for {entry}: struct={len(info["loads"])} readelf={nload_re}')
        raw_sections.append(
            f'=== {entry} ===\n'
            f'sha256={row["sha256"]}\nelf_class={info["elf_class"]} machine={info["machine"]} pt_load_count={len(info["loads"])}\n'
            f'p_align={row["p_align_hex"]} ({row["p_align_dec"]}) -> {row["elf_align_result"]}\n'
            f'GNU_RELRO={row["gnu_relro_present"]} vaddr={r_vaddr} memsz={r_memsz} end_mod_0x4000={r_end_mod} rule={rule} -> {row["relro_result"]}\n'
            f'overall={overall} notes={note}\n'
            f'-- llvm-objdump -p LOAD lines --\n' + '\n'.join(load_od) + '\n'
            f'-- command: {llvm_readelf} -W -l {entry} (exit {re_out.returncode}) --\n{re_out.stdout}{re_out.stderr}\n'
            f'-- command: {llvm_objdump} -p {entry} (exit {od_out.returncode}) --\n{od_out.stdout}{od_out.stderr}\n'
        )

with open(sdir / 'apk-native-inventory.csv', 'w', newline='') as f:
    w = csv.DictWriter(f, fieldnames=fields)
    w.writeheader()
    w.writerows(rows)

from collections import Counter
abi_counts = Counter(r['abi_dir'] for r in rows)
trows = [r for r in rows if r['is_target_abi'] == 'true']
non_target = [r for r in rows if r['is_target_abi'] != 'true']
elf_pass = sum(1 for r in trows if r['elf_align_result'] == 'PASS')
relro_pass = sum(1 for r in trows if r['relro_result'] == 'PASS')
elf_all = bool(trows) and elf_pass == len(trows)
relro_all = bool(trows) and relro_pass == len(trows)

header = [
    'APK Native ELF & GNU_RELRO 16 KB audit (final APK file itself)',
    f'APK={apk}',
    f'APK_SHA256={sha}',
    f'APK_BYTES={size}',
    f'TARGET_ABI={args.abi}',
    f'NDK_DIR={args.ndk}',
    f'llvm-readelf={llvm_readelf}',
    f'llvm-objdump={llvm_objdump}',
    f'ABI_DIR_COUNTS={json.dumps(dict(sorted(abi_counts.items())))}',
    f'TARGET_SO_COUNT={len(trows)} ELF_PASS={elf_pass} RELRO_PASS={relro_pass} ELF_ALL={elf_all} RELRO_ALL={relro_all}',
    'RELRO_RULE=official 3 rules from https://developer.android.com/guide/practices/page-sizes (no RELRO; end%0x4000==0; or RELRO fills RW LOAD remainder)',
    f'NON_TARGET_SO_COUNT={len(non_target)}',
]
for r in non_target:
    header.append(f'NON_TARGET_ENTRY {r["entry"]} ({r["bytes"]} bytes) note={r["notes"]}')
header.append('Non-target explanation: any non-target ABI entries above were listed verbatim from the final APK via unzip -Z1 and audited below in CSV; none were deleted or hidden.')
header.append('')
(sdir / 'elf-16kb-report.txt').write_text('\n'.join(header) + '\n' + '\n'.join(raw_sections))

za_cmd = [str(zipalign), '-c', '-P', '16', '-v', '4', str(apk)]
za = subprocess.run(za_cmd, capture_output=True, text=True)
za_report = (
    f'COMMAND={" ".join(za_cmd)}\nZIPALIGN={zipalign}\nEXIT_CODE={za.returncode}\n'
    + '--- STDOUT ---\n' + za.stdout + '\n--- STDERR ---\n' + za.stderr + '\n'
)
(sdir / 'zipalign-report.txt').write_text(za_report)

as_cmd = [str(apksigner), 'verify', '--verbose', str(apk)]
as1 = subprocess.run(as_cmd, capture_output=True, text=True)
ac_cmd = [str(apksigner), 'verify', '--print-certs', str(apk)]
ac = subprocess.run(ac_cmd, capture_output=True, text=True)
as_report = (
    f'COMMAND={" ".join(as_cmd)}\nAPKSIGNER={apksigner}\nEXIT_CODE={as1.returncode}\n'
    + '--- STDOUT ---\n' + as1.stdout + '\n--- STDERR ---\n' + as1.stderr + '\n'
    f'\nCOMMAND={" ".join(ac_cmd)}\nEXIT_CODE={ac.returncode}\n--- STDOUT ---\n{ac.stdout}\n--- STDERR ---\n{ac.stderr}\n'
)
(sdir / 'apksigner-report.txt').write_text(as_report)

badging = subprocess.run([str(aapt2), 'dump', 'badging', str(apk)], capture_output=True, text=True).stdout
pkg_line = next((ln for ln in badging.splitlines() if ln.startswith('package:')), '')
target_sdk_line = next((ln for ln in badging.splitlines() if ln.startswith('targetSdkVersion:')), '')
native_line = next((ln for ln in badging.splitlines() if ln.startswith('native-code:')), '')
za_pass = za.returncode == 0 and 'Verification successful' in (za.stdout + za.stderr)
as_pass = as1.returncode == 0
cert_sums = re.findall(r'certificate SHA-256 digest: ([0-9a-f]+)', ac.stdout)
(bdir / 'apk-metadata.txt').write_text(
    f'SOURCE_SHA={os.environ.get("SOURCE_SHA", "")}\n'
    f'APK_PATH={apk}\nAPK_ABI={args.abi}\nAPK_SIZE_BYTES={size}\nAPK_SHA256={sha}\n'
    f'AAPT2_BADGING_PACKAGE={pkg_line}\n{target_sdk_line}\n{native_line}\n'
    f'ZIPALIGN_EXIT={za.returncode}\nAPKSIGNER_VERIFY_EXIT={as1.returncode}\n'
    f'CERT_VERIFY_EXIT={ac.returncode}\n'
    f'CERT_PUBLIC_FINGERPRINTS={"; ".join(cert_sums)}\n'
    f'NDK_READELF_VERSION={subprocess.run([str(llvm_readelf), "--version"], capture_output=True, text=True).stdout.splitlines()[0]}\n'
)

summary = dict(
    apk=str(apk), sha256=sha, size=size, target_abi=args.abi, abi_counts=dict(sorted(abi_counts.items())),
    target_so_count=len(trows), elf_pass=elf_pass, relro_pass=relro_pass,
    elf_static_pass=elf_all, relro_static_pass=relro_all,
    static_pass=elf_all and relro_all and za_pass and as_pass,
    target_elf_relro_pass=elf_all and relro_all,
    zipalign_exit=za.returncode, zipalign_pass=za_pass,
    apksigner_exit=as1.returncode, apksigner_pass=as_pass,
    cert_sha256=cert_sums,
)
(sdir / 'static-summary.json').write_text(json.dumps(summary, indent=2) + '\n')
print(json.dumps(summary, indent=2))
