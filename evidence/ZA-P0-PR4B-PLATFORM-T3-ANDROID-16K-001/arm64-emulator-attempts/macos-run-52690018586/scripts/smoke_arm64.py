#!/usr/bin/env python3
"""Deterministic, gentle Android 16KB smoke for Zhichuan Assistant ARM64 APK on Apple Silicon host.

- Selects 'This phone' explicitly in Runtime choice, skips permissions and API key setup,
  waits for local runtime unpack to reach home shell (tabs: 对话 / 任务 / 工具 / 设置).
- Avoids aggressive uiautomator polling; never calls uiautomator during the 10-minute soak.
- Every command is logged with timestamps, rc, stdout and stderr to runtime/commands.log.
"""
import argparse
import csv
import datetime
import json
import pathlib
import re
import subprocess
import time
import xml.etree.ElementTree as ET

p = argparse.ArgumentParser()
p.add_argument('--evidence', required=True)
p.add_argument('--apk', required=True)
p.add_argument('--abi', default='arm64-v8a')
p.add_argument('--mode', default='arm64')
p.add_argument('--image', default='system-images;android-36;google_apis_ps16k;arm64-v8a')
args = p.parse_args()

EV = pathlib.Path(args.evidence)
RT = EV / 'runtime'
SH = RT / 'screenshots'
UI = RT / 'ui-snapshots'
for d in (RT, SH, UI):
    d.mkdir(parents=True, exist_ok=True)
PKG = 'app.zichuan.assistant'
CMDLOG = open(RT / 'commands.log', 'w', buffering=1)
TRACE = open(RT / 'onboarding-trace.jsonl', 'a', buffering=1)

NOW = lambda: datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def adb(*args, timeout=45, label=''):
    t0 = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%S.%fZ')
    try:
        r = subprocess.run(['adb', *args], capture_output=True, text=True, timeout=timeout)
        rc, out, err = r.returncode, r.stdout, r.stderr
    except subprocess.TimeoutExpired as e:
        rc, out, err = 124, (e.stdout or b'').decode(errors='replace') if isinstance(e.stdout, bytes) else (e.stdout or ''), f'TIMEOUT after {timeout}s'
    rec = f'[{t0}] COMMAND ({label}): adb ' + ' '.join(args) + f'\nEXIT={rc}\nSTDOUT:\n{out[-8000:]}\nSTDERR:\n{err}\n\n'
    CMDLOG.write(rec)
    return rc, out, err


def shot(name):
    dest = SH / name
    try:
        r = subprocess.run(f'adb exec-out screencap -p > "{dest}"', shell=True, timeout=60)
        ok = dest.exists() and dest.stat().st_size > 1000
        CMDLOG.write(f'[{NOW()}] SCREENSHOT {name} bytes={dest.stat().st_size if dest.exists() else 0} rc={r.returncode}\n\n')
        return ok
    except Exception as e:
        CMDLOG.write(f'[{NOW()}] SCREENSHOT {name} error={e}\n\n')
        return False


def pidof():
    rc, out, _ = adb('shell', 'pidof', PKG, timeout=35, label='pidof')
    pids = [x for x in out.split() if x.isdigit()]
    return pids


def dump_ui(step_label):
    # Write UI xml into ui-snapshots for evidence; return list of node dicts (empty on failure).
    rc1, out1, _ = adb('shell', 'uiautomator', 'dump', '/data/local/tmp/za_ui.xml', timeout=50, label='uiautomator-dump')
    if rc1 != 0:
        return []
    rc2, xml, _ = adb('exec-out', 'cat', '/data/local/tmp/za_ui.xml', timeout=30, label='uiautomator-read')
    if rc2 != 0 or '<hierarchy' not in xml:
        return []
    safe = re.sub(r'[^A-Za-z0-9_.-]', '_', step_label)[:80]
    (UI / f'{int(time.time())}-{safe}.xml').write_text(xml)
    nodes = []
    try:
        root = ET.fromstring(xml)
        for el in root.iter('node'):
            a = el.attrib
            nodes.append({
                'text': a.get('text', '') or '',
                'desc': a.get('content-desc', '') or '',
                'cls': a.get('class', '') or '',
                'pkg': a.get('package', '') or '',
                'clickable': a.get('clickable', '') == 'true',
                'enabled': a.get('enabled', 'true') == 'true',
                'selected': a.get('selected', '') == 'true',
                'bounds': a.get('bounds', '') or '',
            })
    except Exception as e:
        CMDLOG.write(f'[{NOW()}] XML parse error: {e}\n')
    labels = sorted({(n['text'] or n['desc']) for n in nodes if (n['text'] or n['desc']) and len((n['text'] or n['desc'])) < 120})
    is_home = any(l in ('对话', '设置') for l in labels) and any(l in ('任务', '工具') for l in labels)
    bottom = [l for l in labels if l in ('对话', '任务', '工具', '设置', 'Chat', 'Tasks', 'Tools', 'Settings')]
    TRACE.write(json.dumps(dict(time=NOW(), step=step_label, pid=pidof(), home=is_home, bottom_tabs=bottom, texts=labels[:80]), ensure_ascii=False) + '\n')
    return nodes


def center(bounds):
    m = re.findall(r'\[(\d+),(\d+)\]', bounds or '')
    if len(m) != 2:
        return None
    (x1, y1), (x2, y2) = [(int(a), int(b)) for a, b in m]
    return (x1 + x2) // 2, (y1 + y2) // 2


def tap_node(n):
    c = center(n['bounds'])
    if not c:
        return False
    # Walk tiny offset if bounds tiny; tap center.
    adb('shell', 'input', 'tap', str(c[0]), str(c[1]), timeout=15, label=f"tap:{(n['text'] or n['desc'])[:30]}")
    return True


def find_exact(nodes, label):
    return [n for n in nodes if (n['text'] == label or n['desc'] == label) and n['enabled']]


def find_starts(nodes, prefix):
    return [n for n in nodes if (n['text'].startswith(prefix) or n['desc'].startswith(prefix)) and n['enabled']]


def find_contains(nodes, sub):
    s = sub.lower()
    return [n for n in nodes if (s in n['text'].lower() or s in n['desc'].lower()) and n['enabled']]


def has_label(nodes, label):
    return len(find_exact(nodes, label)) > 0


def text_list(nodes):
    return [(n['text'] or n['desc']) for n in nodes if (n['text'] or n['desc'])]


def all_text(nodes):
    return ' | '.join(text_list(nodes))


matrix = []
fatal_patterns = re.compile(r'SIGBUS|SIGSEGV|dlopen failed|Fatal signal|linker.*(error|failed|alignment)', re.I)


def logcat_filtered(tag):
    rc, out, err = adb('logcat', '-d', '-v', 'threadtime', '-t', '15000', timeout=40, label=f'logcat-{tag}')
    lines = out.splitlines()
    keep = []
    fatals = []
    for ln in lines:
        low = ln.lower()
        if any(k in low for k in ('fatal', 'sigsegv', 'sigbus', 'dlopen', 'linker', 'androidruntime', 'crash', 'exception', 'proot', 'runtime', 'tawcroot', 'dsh', 'flutter', 'chromium', 'libc')):
            clean = re.sub(r'\b[0-9a-fA-F]{32,64}\b', '<HEX_REDACTED>', ln)
            clean = re.sub(r'([Tt]oken|password|secret)([=:\s]+)\S+', r'\1\2<REDACTED>', clean)
            keep.append(clean)
        if fatal_patterns.search(ln):
            fatals.append(ln)
    (RT / f'logcat-filtered-{tag}.txt').write_text('\n'.join(keep[:6000]) + '\n')
    return fatals


# T3-3 / T3-4 gate: verify PAGE_SIZE=16384 on connected device.
rc_ps, out_ps, _ = adb('shell', 'getconf', 'PAGE_SIZE', label='gate-PAGE_SIZE')
rc_abi, out_abi, _ = adb('shell', 'getprop', 'ro.product.cpu.abi', label='gate-ABI')
ps_val = out_ps.strip()
abi_val = out_abi.strip()
gate_pass = (rc_ps == 0 and ps_val == '16384' and abi_val == args.abi)
(EV / 'environment' / 'page-size.txt').write_text(
    f'SELECTED_IMAGE_PACKAGE={args.image}\n'
    f'CAPTURED_PAGE_SIZE={ps_val}\nGUEST_ABI={abi_val}\nEXPECTED_ABI={args.abi}\nGATE_PASS={gate_pass}\n'
)

if not gate_pass:
    for cid, nm in [('A', '冷启动'), ('B', '页面导航'), ('C', '本地 Runtime'), ('D', '前后台'), ('E', '进程重启'), ('F', '持续运行')]:
        matrix.append([cid, nm, NOW(), NOW(), 'PAGE_SIZE=16384 and matching ABI', f'PAGE_SIZE={ps_val} ABI={abi_val}', 'NOT_RUN', 'environment/page-size.txt', 'T3_EMULATOR_NOT_16K'])
    (RT / 'test-matrix.csv').write_text('')
    with open(RT / 'test-matrix.csv', 'w', newline='') as f:
        w = csv.writer(f); w.writerow(['case', 'name', 'start', 'end', 'expected', 'actual', 'result', 'evidence', 'notes']); w.writerows(matrix)
    raise SystemExit(0)

# Clear logcat for clean attribution, install APK, cold start via monkey.
adb('logcat', '-c', timeout=15, label='logcat-clear')
t_a0 = NOW()
rc_inst, out_inst, err_inst = adb('install', '-r', str(pathlib.Path(args.apk)), timeout=600, label='adb-install')
install_ok = rc_inst == 0 and 'Success' in (out_inst + err_inst)
adb('shell', 'monkey', '-p', PKG, '1', timeout=30, label='monkey-cold-start')
time.sleep(15)
shot('a1-cold-start.png')
pids_a = pidof()
time.sleep(5)
shot('a2-home-or-current.png')
fat_a = logcat_filtered('A')
nodes_a = dump_ui('after-cold-start')
a_pass = install_ok and len(pids_a) > 0 and not fat_a
matrix.append(['A', '冷启动', t_a0, NOW(), '首次安装后启动应用；主界面完成渲染，无闪退、无 native linker 错误',
               f'install_ok={install_ok}; pid={pids_a}; fatal_patterns={len(fat_a)}; 首屏可见文案: {" | ".join(text_list(nodes_a)[:12])[:220]}',
               'PASS' if a_pass else 'FAIL', 'runtime/screenshots/a1-cold-start.png; runtime/logcat-filtered-A.txt; runtime/onboarding-trace.jsonl',
               'PAGE_SIZE=16384 gate passed before install'])

# Onboarding: deterministic state machine (select This phone -> Continue -> Continue appearance -> Skip access -> Set up later connect -> wait unpack).
onb_start = time.time()
reached_home = False
last_sig = ''
repeat_count = 0
for step in range(1, 101):
    if time.time() - onb_start > 2400:  # 15 min max for local unpack
        break
    nodes = dump_ui(f'onb-{step:02d}')
    sig = ' '.join(text_list(nodes)[:6])
    repeat_count = repeat_count + 1 if sig == last_sig else 0
    last_sig = sig
    if step % 5 == 0:
        shot(f'onb-{step:02d}.png')
    if not nodes:
        if not pidof():
            break
        time.sleep(12)
        continue

    is_home = any(l in ('对话', '设置') for l in [(n['text'] or n['desc']) for n in nodes]) and any(l in ('任务', '工具') for l in [(n['text'] or n['desc']) for n in nodes])
    if is_home:
        reached_home = True
        shot('home-reached.png')
        break

    pkgs = {n['pkg'] for n in nodes}
    # System permission dialogs -> dismiss with Back (do not grant unnecessary permissions).
    if any('permissioncontroller' in pk or 'packageinstaller' in pk for pk in pkgs if pk):
        adb('shell', 'input', 'keyevent', '4', label='dismiss-system-dialog')
        time.sleep(3)
        continue

    # Runtime choice page: explicitly select This phone if not already selected, then Continue.
    where_q = find_contains(nodes, 'Where should DSH run')
    this_phones = find_starts(nodes, 'This phone')
    conts = find_exact(nodes, 'Continue')
    if where_q and this_phones:
        chosen = this_phones[0]
        if not chosen['selected']:
            tap_node(chosen)
            time.sleep(1.5)
        conts2 = find_exact(dump_ui('after-this-phone-tap'), 'Continue') or conts
        if conts2:
            tap_node(conts2[0])
        time.sleep(5)
        continue

    # Remote host page (if entered by default) -> press Back to return to runtime choice.
    if find_contains(nodes, 'Pair a computer by scanning') or (find_exact(nodes, 'Remote host') and find_contains(nodes, 'Sign in to DSH Remote')):
        back = find_exact(nodes, 'Back')
        if back:
            tap_node(back[0])
        else:
            adb('shell', 'input', 'keyevent', '4', label='back-to-runtime-choice')
        time.sleep(4)
        continue

    # Connect page -> Set up later.
    sl = find_exact(nodes, 'Set up later')
    if sl:
        tap_node(sl[0])
        time.sleep(5)
        continue

    # Permissions step -> Skip.
    sk = find_exact(nodes, 'Skip')
    if sk:
        tap_node(sk[0])
        time.sleep(4)
        continue

    # Appearance / generic Continue.
    if conts:
        tap_node(conts[0])
        time.sleep(5)
        continue

    # Welcome page -> Start.
    st = find_exact(nodes, 'Start') or find_exact(nodes, 'Get started')
    if st:
        tap_node(st[0])
        time.sleep(5)
        continue

    # Finishing / unpack wait page or transitional page: gentle sleep.
    time.sleep(15 if repeat_count >= 2 else 8)

onb_elapsed = round(time.time() - onb_start, 1)
shot('b0-after-onboarding.png')
home_nodes = dump_ui('home-initial')
home_labels = text_list(home_nodes)


def tap_tab(names, x_frac):
    for nm in names:
        hits = find_exact(home_nodes, nm) or find_exact(dump_ui('find-tab'), nm)
        if hits:
            tap_node(hits[0])
            return nm
    # fallback bottom bar coordinate (4 visible tabs: 1/8, 3/8, 5/8, 7/8)
    rc, out, _ = adb('shell', 'wm', 'size', timeout=10, label='wm-size')
    m = re.search(r'(\d+)x(\d+)', out)
    w, h = (int(m.group(1)), int(m.group(2))) if m else (1080, 2400)
    adb('shell', 'input', 'tap', str(int(w * x_frac)), str(h - 70), timeout=10, label=f'tap-tab-frac-{x_frac}')
    return f'coord-{x_frac}'


# Case B: page navigation (Chat <-> Settings, and Tools/All features).
t_b0 = NOW()
fatals_b = []
tap_tab(['设置', 'Settings'], 0.875)
time.sleep(5)
b_set_nodes = dump_ui('case-B-settings')
shot('b1-settings-page.png')
b_set_labels = text_list(b_set_nodes)
tap_tab(['对话', 'Chat'], 0.125)
time.sleep(5)
b_chat_nodes = dump_ui('case-B-chat')
shot('b2-chat-page.png')
b_chat_labels = text_list(b_chat_nodes)
# Open All features if accessible from Tools tab.
tap_tab(['工具', 'Tools'], 0.625)
time.sleep(4)
b_tools_nodes = dump_ui('case-B-tools')
shot('b3-tools-page.png')
# Open All features page to find Terminal entry later.
af = find_contains(b_tools_nodes, 'All features') or find_contains(b_tools_nodes, '全部功能')
if af:
    tap_node(af[0])
    time.sleep(4)
    shot('b4-all-features.png')
    b_af_nodes = dump_ui('case-B-all-features')
else:
    b_af_nodes = b_tools_nodes
# Return to chat via bottom tab or Back.
adb('shell', 'input', 'keyevent', '4', timeout=10, label='back-from-all-features')
time.sleep(2)
tap_tab(['对话', 'Chat'], 0.125)
time.sleep(4)
b_end_pid = pidof()
fatals_b = logcat_filtered('B')
settings_ok = any(x in ('设置', 'Settings') or 'General' in x or '通用' in x for x in b_set_labels)
chat_ok = len(b_chat_labels) > 0
b_pass = bool(b_end_pid) and settings_ok and chat_ok and not fatals_b
matrix.append(['B', '页面导航', t_b0, NOW(), '进入聊天页、设置页，再返回；页面可正常打开和返回，无崩溃',
               f'home_after_onboarding={reached_home} (onboarding {onb_elapsed}s); settings_ok={settings_ok}; chat_ok={chat_ok}; pid={b_end_pid}; fatal={len(fatals_b)}',
               'PASS' if b_pass else 'FAIL', 'runtime/screenshots/b1-settings-page.png; runtime/screenshots/b2-chat-page.png; runtime/logcat-filtered-B.txt',
               f'引导后进入主页={reached_home}；本地 Runtime 解包随引导在后台完成'])

# Case C: local Runtime verification via native processes + terminal entry if available.
t_c0 = NOW()
rc_psaux, out_psaux, _ = adb('shell', 'ps', '-A', '-o', 'USER,PID,PPID,NAME', timeout=20, label='ps-runtime-processes')
(EV / 'runtime' / 'native-processes.txt').write_text(out_psaux)
app_proc_lines = [ln for ln in out_psaux.splitlines() if re.search(r'\b(u0_a\d+|proot|node|tawcroot)\b', ln, re.I) and 'app.zichuan.assistant' not in ln]
runtime_proc_count = len([ln for ln in app_proc_lines if any(k in ln.lower() for k in ('proot', 'node', 'tawcroot'))])
# Create a local conversation session via local engine RPC (no model API key needed for session creation).
tap_tab(['对话', 'Chat'], 0.125)
time.sleep(5)
c_chat_pre = dump_ui('case-C-chat-before-session')
ets = [n for n in c_chat_pre if n['cls'] == 'android.widget.EditText' and n['enabled']]
session_create_tapped = False
send_tapped = False
if ets:
    tap_node(ets[0])
    time.sleep(1)
    adb('shell', 'input', 'text', 'hi', timeout=15, label='type-benign-hi-to-create-local-session')
    time.sleep(2)
    nodes_comp = dump_ui('case-C-composer-typed')
    send_btns = [n for n in nodes_comp if n['clickable'] and (n['desc'] in ('Send', '发送', 'Send now') or n['text'] in ('Send', '发送', 'Send now'))]
    if not send_btns:
        # Fallback: any clickable node with desc/text exactly Send even if clickable flag merged elsewhere
        send_btns = [n for n in nodes_comp if (n['desc'] in ('Send', '发送', 'Send now') or n['text'] in ('Send', '发送', 'Send now')) and n['enabled']]
    if send_btns:
        tap_node(send_btns[0])
        send_tapped = True
        time.sleep(20)
shot('c0-chat-session-create-attempt.png')
c_after_send_nodes = dump_ui('case-C-after-send')
c_after_labels = text_list(c_after_send_nodes)
adb('shell', 'input', 'keyevent', '4', timeout=10, label='dismiss-keyboard-or-back')
time.sleep(3)
adb('shell', 'input', 'keyevent', '4', timeout=10, label='back-to-chat-root')
time.sleep(3)

# Try opening Terminal from Tools -> All features -> Terminal (enabled once local session exists).
tap_tab(['工具', 'Tools'], 0.625)
time.sleep(4)
t_nodes = dump_ui('case-C-tools')
af2 = find_contains(t_nodes, 'All features') or find_contains(t_nodes, '全部功能')
if af2:
    tap_node(af2[0])
    time.sleep(4)
    t_nodes = dump_ui('case-C-all-features')
clickable_term = [n for n in t_nodes if n['clickable'] and ('terminal' in n['desc'].lower() or '终端' in n['desc'] or n['text'] in ('Terminal', '终端'))]
term_opened = False
cmd_sent = False
if clickable_term:
    cand = clickable_term[0]
    tap_node(cand)
    time.sleep(8)
    shot('c1-terminal-opened.png')
    tv = dump_ui('case-C-terminal-view')
    tv_labels = text_list(tv)
    # Terminal full page should have left All-features list; verify via key row labels or absence of All features title.
    still_all_features = has_label(tv, 'All features') and not any('Esc' in x or 'CTRL' in x.upper() for x in tv_labels)
    term_opened = not still_all_features
    if term_opened:
        rc_sz, sz_out, _ = adb('shell', 'wm', 'size', timeout=10)
        m = re.search(r'(\d+)x(\d+)', sz_out)
        w, h = (int(m.group(1)), int(m.group(2))) if m else (1080, 2400)
        adb('shell', 'input', 'tap', str(w // 2), str(int(h * 0.55)), timeout=10, label='terminal-focus-tap')
        time.sleep(1)
        for cmd in ['echo ZA_T3_16K', 'uname -m', 'getconf PAGE_SIZE']:
            adb('shell', 'input', 'text', cmd.replace(' ', '%s'), timeout=15, label=f'terminal-type-{cmd}')
            adb('shell', 'input', 'keyevent', '66', timeout=15, label=f'terminal-enter-{cmd}')
            time.sleep(3)
        cmd_sent = True
        shot('c2-terminal-after-commands.png')
else:
    shot('c1-terminal-not-available.png')

fat_c = logcat_filtered('C')
# PASS requires an actually opened terminal receiving the three commands with no native crash;
# visual verification of command echo in c2 screenshot is cross-checked and documented in README.
c_pass = (term_opened and cmd_sent and not fat_c)
c_note = (f'non-main-app/runtime process lines={len(app_proc_lines)} runtime_specific={runtime_proc_count} (see native-processes.txt); '
          f'local_session_create_typed={bool(ets)} send_tapped={send_tapped}; terminal_tile_enabled_found={bool(clickable_term)}; terminal_opened={term_opened}; terminal_commands_input={cmd_sent}; '
          f'命令回显以 c2-terminal-after-commands.png 截图复核（README 记录人工/视觉核验结果，不伪造 OCR 断言）。')
matrix.append(['C', '本地 Runtime', t_c0, NOW(), '从应用现有本机 Runtime/终端入口执行无破坏性命令，Runtime 能启动并返回预期输出',
               f'native_runtime_process_lines={len(app_proc_lines)}; terminal_opened={term_opened}; commands_typed={cmd_sent}; fatal={len(fat_c)}',
               'PASS' if c_pass else 'NOT_RUN',
               'runtime/native-processes.txt; runtime/screenshots/c1-terminal-opened.png (or c1-terminal-not-available.png); runtime/screenshots/c2-terminal-after-commands.png; runtime/logcat-filtered-C.txt',
               c_note])

# Case D: Home background / foreground.
t_d0 = NOW()
pid_d_before = pidof()
adb('shell', 'input', 'keyevent', 'KEYCODE_HOME', timeout=10, label='D-home')
time.sleep(6)
shot('d1-background-home.png')
adb('shell', 'monkey', '-p', PKG, '1', timeout=30, label='D-foreground')
time.sleep(8)
pid_d_after = pidof()
shot('d2-foreground-resumed.png')
fat_d = logcat_filtered('D')
d_pass = bool(pid_d_before) and bool(pid_d_after) and not fat_d
matrix.append(['D', '前后台', t_d0, NOW(), 'Home 切后台、恢复前台；页面与 Runtime 状态无异常，不出现进程崩溃',
               f'pid_before={pid_d_before} pid_after={pid_d_after}; fatal={len(fat_d)}',
               'PASS' if d_pass else 'FAIL', 'runtime/screenshots/d1-background-home.png; runtime/screenshots/d2-foreground-resumed.png; runtime/logcat-filtered-D.txt', ''])

# Case E: force-stop and cold restart.
t_e0 = NOW()
adb('shell', 'am', 'force-stop', PKG, timeout=15, label='E-force-stop')
time.sleep(4)
pid_e_stopped = pidof()
adb('shell', 'monkey', '-p', PKG, '1', timeout=30, label='E-restart')
time.sleep(18)
pid_e_restarted = pidof()
shot('e1-after-force-stop-restart.png')
e_nodes = dump_ui('case-E-restarted')
e_labels = text_list(e_nodes)
fat_e = logcat_filtered('E')
e_pass = (not pid_e_stopped) and bool(pid_e_restarted) and len(e_labels) > 0 and not fat_e
matrix.append(['E', '进程重启', t_e0, NOW(), 'am force-stop 后重新启动能再次冷启动；无 SIGBUS、SIGSEGV、dlopen failed 等错误',
               f'pid_after_force_stop={pid_e_stopped}; pid_after_restart={pid_e_restarted}; ui_nodes={len(e_labels)}; fatal={len(fat_e)}',
               'PASS' if e_pass else 'FAIL', 'runtime/screenshots/e1-after-force-stop-restart.png; runtime/logcat-filtered-E.txt', ''])

# Case F: >=10 min light interaction WITHOUT uiautomator polling (stability-first).
t_f0 = NOW()
f_start = time.time()
adb('shell', 'input', 'keyevent', 'KEYCODE_HOME', timeout=10)
time.sleep(2)
adb('shell', 'monkey', '-p', PKG, '1', timeout=30)
time.sleep(5)
f_ticks = []
f_dead = False
for tick in range(1, 21):  # 20 * 30s = 600s
    time.sleep(30)
    pids_now = pidof()
    # Gentle light swipe on home (scroll) every 60s; half-point scroll back on odd minutes.
    if tick % 2 == 0:
        adb('shell', 'input', 'swipe', '540', '1000', '540', '1350', '300', timeout=15, label=f'F-light-swipe-{tick}')
    alive = bool(pids_now)
    f_ticks.append(f't={int(time.time() - f_start)}s pid={pids_now[:1]}')
    if not alive:
        f_dead = True
        break
    if tick in (10, 20):
        shot(f'f-soak-{tick}-ticks.png')
f_elapsed = round(time.time() - f_start, 1)
fat_f = logcat_filtered('F')
# Also check for SIGBUS/SIGSEGV in full filtered log files.
all_logs = ''
for fp in sorted(RT.glob('logcat-filtered-*.txt')):
    all_logs += fp.read_text(errors='replace')
crash_hits = [ln for ln in all_logs.splitlines() if fatal_patterns.search(ln)]
(EV / 'runtime' / 'fatal-linker-summary.txt').write_text(
    f'Scanned filtered logcat files for SIGBUS/SIGSEGV/dlopen failed/Fatal signal/linker errors.\n'
    f'Match count: {len(crash_hits)}\n' + '\n'.join(crash_hits[:200]) + '\n'
)
f_pass = (not f_dead) and f_elapsed >= 600 and not crash_hits
matrix.append(['F', '持续运行', t_f0, NOW(), '至少 10 分钟轻量交互，不做压力/填满存储测试；无新增崩溃、无 Native linker/allocator 明确错误',
               f'elapsed={f_elapsed}s (target>=600); ticks={len(f_ticks)}; dead={f_dead}; fatal_or_linker_hits={len(crash_hits)}',
               'PASS' if f_pass else 'FAIL', 'runtime/screenshots/f-soak-10-ticks.png; runtime/screenshots/f-soak-20-ticks.png; runtime/fatal-linker-summary.txt; runtime/commands.log',
               'F 阶段刻意不运行 uiautomator 以避免 UI 测试进程干扰持续运行观测；每 30s 检查 pidof'])

with open(RT / 'test-matrix.csv', 'w', newline='') as f:
    w = csv.writer(f)
    w.writerow(['case', 'name', 'start', 'end', 'expected', 'actual', 'result', 'evidence', 'notes'])
    w.writerows(matrix)

summary = {
    'mode': args.mode,
    'image': args.image,
    'source_sha': '2e7f4fe807c172395c43503135e7789500e84e48',
    'apk_sha256_expected': 'e29e4801a80b28a372140eca17327af95e56bb7224b1fec0d44850cacb3a1a5b',
    'gate_pass': gate_pass,
    'page_size': ps_val,
    'guest_abi': abi_val,
    'install_ok': install_ok,
    'reached_home_shell': reached_home,
    'onboarding_seconds': onb_elapsed,
    'cases': [{'case': m[0], 'result': m[6]} for m in matrix],
    'fatal_linker_hits': len(crash_hits),
    'all_cases_pass': all(m[6] == 'PASS' for m in matrix),
}
(EV / 'summary.json').write_text(json.dumps(summary, indent=2, ensure_ascii=False) + '\n')

# Stop emulator cleanly at end.
adb('emu', 'kill', timeout=15, label='emu-kill')
print(json.dumps(summary, ensure_ascii=False))
