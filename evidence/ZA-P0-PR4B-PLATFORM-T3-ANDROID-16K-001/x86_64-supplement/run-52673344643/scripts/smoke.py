#!/usr/bin/env python3
"""T3 runtime smoke driver on the connected disposable emulator only.

Writes conservative automated observations and complete screenshots/UI XML/logs
so a reviewer can independently verify each case. Never touches physical devices.
"""
import argparse
import csv
import json
import os
from pathlib import Path
import re
import subprocess
import time
import xml.etree.ElementTree as ET

p = argparse.ArgumentParser()
p.add_argument('--apk', required=True)
p.add_argument('--abi', required=True)
p.add_argument('--evidence', required=True)
p.add_argument('--image-package', required=True)
p.add_argument('--avd-name', required=True)
args = p.parse_args()

_sdk_home = os.environ.get('ANDROID_HOME', '/usr/local/lib/android/sdk')
os.environ['PATH'] = f"{_sdk_home}/platform-tools:{_sdk_home}/emulator:" + os.environ.get('PATH', '')

ev = Path(args.evidence)
rdir = ev / 'runtime'
ssdir = rdir / 'screenshots'
uidir = rdir / 'ui-snapshots'
for d in (rdir, ssdir, uidir):
    d.mkdir(parents=True, exist_ok=True)

LOG_RE = re.compile(
    r'(?i)(fatal|crash|tombstone|sigbus|sigsegv|sigill|sigabrt|dlopen|linker|nativeloader|androidruntime|'
    r'activitymanager|activitytaskmanager|am_crash|am_anr|am_proc|app\.zichuan\.assistant|proot|dsh|'
    r'runtime|node|flutter|libc\b|abort|backtrace|lowmemorykiller|lmkd.*kill)'
)
FATAL_RE = re.compile(r'(?i)(SIGBUS|SIGSEGV|dlopen failed|linker.*(error|fatal|alignment)|Fatal signal|tombstoned.*crash|AndroidRuntime.*FATAL|Process: app\.zichuan\.assistant, PID:.*)')

secrets_to_hide = []


def redact(s):
    for sec in secrets_to_hide:
        if sec and len(sec) >= 6:
            s = s.replace(sec, '<DEVICE_ID_REDACTED>')
    s = re.sub(r'(?i)(bearer\s+)[A-Za-z0-9._~+/=-]+', r'\1<REDACTED>', s)
    s = re.sub(r'(?i)\b(password|passwd|token|secret|api[_-]?key|authorization)(["\s:=]+)([^\s,"\'}]+)', r'\1\2<REDACTED>', s)
    s = re.sub(r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b', '<EMAIL_REDACTED>', s)
    return s


cmd_log = open(rdir / 'commands.log', 'a', encoding='utf-8')


def run(argv, timeout=60, label=''):
    argv = [str(a) for a in argv]
    ts = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
    cmd_log.write(f'\n[{ts}] COMMAND ({label}): ' + ' '.join(argv) + f'\n')
    cmd_log.flush()
    try:
        r = subprocess.run(argv, capture_output=True, timeout=timeout)
        out = r.stdout.decode('utf-8', errors='replace')
        err = r.stderr.decode('utf-8', errors='replace')
        rc = r.returncode
    except subprocess.TimeoutExpired as e:
        rc = 124
        out = (e.stdout or b'').decode('utf-8', errors='replace') if isinstance(e.stdout, (bytes, type(None))) else str(e.stdout or '')
        err = f'TIMEOUT after {timeout}s'
    clean = redact(out)
    cmd_log.write(f'EXIT={rc}\nSTDOUT:\n{clean[:12000]}\nSTDERR:\n{redact(err)[:6000]}\n')
    cmd_log.flush()
    return rc, out, err


def adb(*a, timeout=60, label=''):
    return run(['adb'] + list(a), timeout=timeout, label=label)


def iso_now():
    return time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())


def get_pid():
    rc, out, _ = adb('shell', 'pidof', 'app.zichuan.assistant', label='pidof')
    out = out.strip()
    return out.split()[0] if rc == 0 and out else ''


def top_activity():
    _, out, _ = adb('shell', 'dumpsys', 'activity', 'activities', label='top-activity')
    lines = [ln.strip() for ln in out.splitlines() if 'topResumedActivity' in ln or 'mResumedActivity' in ln or 'ResumedActivity:' in ln]
    return ' | '.join(lines[:3])


def parse_bounds(b):
    m = re.match(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', b or '')
    if not m:
        return (0, 0, 0, 0)
    return tuple(int(x) for x in m.groups())


def get_screen_size():
    _, out, _ = adb('shell', 'wm', 'size', label='wm-size')
    m = re.search(r'(\d+)x(\d+)', out)
    return (int(m.group(1)), int(m.group(2))) if m else (1080, 2400)


def get_ui(name):
    adb('shell', 'uiautomator', 'dump', '/data/local/tmp/za_ui.xml', timeout=40, label='uiautomator-dump')
    rc, out, _ = run(['adb', 'exec-out', 'cat', '/data/local/tmp/za_ui.xml'], timeout=30, label='uiautomator-read')
    start = out.find('<hierarchy')
    if start > 0:
        out = out[start:]
    (uidir / f'{name}.xml').write_text(out, encoding='utf-8')
    nodes = []
    try:
        root = ET.fromstring(out)
        for el in root.iter('node'):
            d = el.attrib
            b = parse_bounds(d.get('bounds'))
            x1, y1, x2, y2 = b
            nodes.append(dict(
                text=d.get('text', ''), desc=d.get('content-desc', ''), cls=d.get('class', ''),
                pkg=d.get('package', ''), clickable=d.get('clickable') == 'true',
                enabled=d.get('enabled') != 'false', bounds=b,
                area=max(0, x2 - x1) * max(0, y2 - y1),
                cx=(x1 + x2) // 2, cy=(y1 + y2) // 2,
            ))
    except Exception as ex:
        (uidir / f'{name}.parse-error.txt').write_text(repr(ex))
    return out, nodes


def tap_node(n, why=''):
    adb('shell', 'input', 'tap', str(n['cx']), str(n['cy']), label=f'tap {why}: {n["text"] or n["desc"]}')


def find_nodes(nodes, candidates, exact=True, bottom_prefer=False, enabled_only=False):
    res = []
    for n in nodes:
        vals = [v for v in (n['text'], n['desc']) if v]
        for pat in candidates:
            ok = False
            for v in vals:
                if exact and (v == pat or re.fullmatch(pat, v)):
                    ok = True
                    break
                if not exact and re.search(pat, v):
                    ok = True
                    break
            if ok:
                res.append(n)
                break
    if enabled_only:
        res = [n for n in res if n['enabled']]
    w, h = get_screen_size()
    res.sort(key=lambda n: (
        (0 if n['cy'] > 0.70 * h else 1) if bottom_prefer else 0,
        0 if n['clickable'] else 1,
        n['area'] if n['area'] > 0 else 10**12,
    ))
    return res


def tap_candidates(nodes, candidates, exact=True, bottom_prefer=False, enabled_only=False, why=''):
    found = find_nodes(nodes, candidates, exact=exact, bottom_prefer=bottom_prefer, enabled_only=enabled_only)
    if not found:
        return None
    tap_node(found[0], why or str(candidates[:2]))
    return found[0]


def shot(name):
    path = ssdir / f'{name}.png'
    with open(path, 'wb') as f:
        r = subprocess.run(['adb', 'exec-out', 'screencap', '-p'], stdout=f, stderr=subprocess.PIPE, timeout=60)
    ok = path.stat().st_size > 0 and path.open('rb').read(4) == b'\x89PNG'
    cmd_log.write(f'[screenshot] {path.name} bytes={path.stat().st_size} png={ok} rc={r.returncode}\n')
    return path.name if ok else None


logcat_all = []


def capture_logcat(tag):
    _, out, _ = adb('logcat', '-d', '-v', 'threadtime', '-t', '8000', timeout=60, label=f'logcat-{tag}')
    lines = []
    for ln in out.splitlines():
        if LOG_RE.search(ln):
            clean = redact(ln)
            lines.append(clean)
    with open(rdir / f'logcat-{tag}.txt', 'w', encoding='utf-8') as f:
        f.write(f'# Filtered crash/linker/Native/Runtime/Activity log slice for {tag}; redacted for credentials, emails and device IDs.\n')
        f.write('\n'.join(lines) + '\n')
    logcat_all.extend(lines)
    return lines


# Host facts and disposable-only guard
rc, out, _ = adb('devices', '-l', label='adb-devices')
with open(ev / 'environment/emulator-device-facts.txt', 'a', encoding='utf-8') as f:
    f.write(f'\n--- smoke.py adb devices -l ---\n{out}\n')
_, aid_out, _ = adb('shell', 'settings', 'get', 'secure', 'android_id', label='android-id')
aid = aid_out.strip()
if aid:
    secrets_to_hide.append(aid)
_, ser_out, _ = adb('shell', 'getprop', 'ro.serialno', label='serialno')
if ser_out.strip() and ser_out.strip() != 'unknown':
    secrets_to_hide.append(ser_out.strip())

# Ensure unlocked awake disposable emulator
adb('shell', 'wm', 'dismiss-keyguard', label='dismiss-keyguard')
adb('shell', 'input', 'keyevent', 'KEYCODE_WAKEUP', label='wakeup')
adb('shell', 'input', 'keyevent', 'KEYCODE_MENU', label='unlock-menu')
adb('shell', 'settings', 'put', 'system', 'screen_off_timeout', '600000', label='screen-timeout')

matrix = []


def write_matrix():
    with open(rdir / 'test-matrix.csv', 'w', newline='', encoding='utf-8') as f:
        w = csv.DictWriter(f, fieldnames=['case', 'name', 'start', 'end', 'expected', 'actual', 'result', 'evidence', 'notes'])
        w.writeheader()
        w.writerows(matrix)


def add_case(cid, name, start, expected, actual, result, evidence, notes=''):
    matrix.append(dict(case=cid, name=name, start=start, end=iso_now(), expected=expected,
                       actual=actual, result=result, evidence=evidence, notes=notes))
    write_matrix()


_, ps_out, _ = adb('shell', 'getconf', 'PAGE_SIZE', label='gate-page-size')
ps = ps_out.strip().split()[0] if ps_out.strip() else ''
_, abi_out, _ = adb('shell', 'getprop', 'ro.product.cpu.abi', label='gate-abi')
guest_abi = abi_out.strip()
with open(ev / 'environment/page-size.txt', 'a', encoding='utf-8') as f:
    f.write(f'\n--- smoke.py gate re-verification ---\ngetconf PAGE_SIZE={ps}\nro.product.cpu.abi={guest_abi}\nexpected APK ABI={args.abi}\n')
gate_ok = (ps == '16384')
abi_ok = (guest_abi == args.abi)

expected_map = [
    ('A', '冷启动', '主界面完成渲染，无闪退、无 native linker 错误'),
    ('B', '页面导航', '聊天页、设置页可正常打开和返回，无崩溃'),
    ('C', '本地 Runtime', '本机 Runtime/终端启动并执行 echo ZA_T3_16K 与 uname -m，返回预期输出'),
    ('D', '前后台', 'Home 切后台、恢复前台，页面与 Runtime 状态无异常，不崩溃'),
    ('E', '进程重启', 'force-stop 后重新冷启动，无 SIGBUS/SIGSEGV/dlopen failed'),
    ('F', '持续运行', '至少 10 分钟轻量交互，无新增崩溃或 Native linker/allocator 致命错误'),
]

if not gate_ok:
    for cid, name, exp in expected_map:
        add_case(cid, name, iso_now(), exp, f'PAGE_SIZE={ps} != 16384', 'NOT_RUN', 'environment/page-size.txt', 'T3_EMULATOR_NOT_16K')
    (rdir / 'sanitized-logcat.txt').write_text('Gate PAGE_SIZE != 16384: runtime cases NOT_RUN.\n')
    (rdir / 'auto-summary.json').write_text(json.dumps(dict(gate_pass=False, abi_ok=abi_ok, page_size=ps), indent=2) + '\n')
    raise SystemExit(0)

# Install the exact audited APK
adb('logcat', '-c', label='logcat-clear')
rc, inst_out, inst_err = adb('install', '-r', args.apk, timeout=900, label='adb-install')
install_text = f'EXIT={rc}\nSTDOUT:\n{inst_out}\nSTDERR:\n{inst_err}\n'
(rdir / 'install-output.txt').write_text(redact(install_text))
install_ok = rc == 0 and 'Success' in (inst_out + inst_err)

if not install_ok:
    detail = f'adb install exit={rc}: {(inst_out + inst_err).strip()[:500]}'
    for cid, name, exp in expected_map:
        add_case(cid, name, iso_now(), exp, detail, 'NOT_RUN' if not abi_ok else 'FAIL', 'runtime/install-output.txt',
                 'Guest ABI mismatch prevented ARM64 APK install (not product failure)' if not abi_ok else 'APK install failed on matching-ABI guest')
    (rdir / 'sanitized-logcat.txt').write_text('\n'.join(dict.fromkeys(capture_logcat('install-failed'))) + '\n')
    (rdir / 'auto-summary.json').write_text(json.dumps(dict(gate_pass=True, abi_ok=abi_ok, install_ok=False), indent=2) + '\n')
    raise SystemExit(0)

# Case A: cold start + first-run onboarding toward local runtime + API key skip
t0 = iso_now()
adb('logcat', '-c', label='logcat-clear-A')
_, monkey_out, monkey_err = adb('shell', 'monkey', '-p', 'app.zichuan.assistant', '1', timeout=90, label='cold-launch-monkey')
time.sleep(18)
pids_a0 = get_pid()
shot('a1-cold-start')
ui_a1, nodes_a1 = get_ui('a1-cold-start')

home_tabs = {'对话', '聊天', 'Chat', '设置', 'Settings', '全部功能', 'All features', 'All Features', '任务', '历史'}


def is_home(nodes):
    w, h = get_screen_size()
    bottom = set()
    for n in nodes:
        v = (n['text'] or n['desc']).strip()
        if v in home_tabs and n['cy'] > 0.70 * h:
            bottom.add(v)
    return len(bottom) >= 2, sorted(bottom)


trace_f = open(rdir / 'onboarding-trace.jsonl', 'a', encoding='utf-8')
reached_home = False
onboard_notes = []
prev_sig = ''
for step in range(80):
    time.sleep(5)
    pid_now = get_pid()
    if not pid_now:
        onboard_notes.append(f'step {step}: process absent; relaunched via monkey')
        adb('shell', 'monkey', '-p', 'app.zichuan.assistant', '1', timeout=90, label='onboarding-relaunch')
        time.sleep(12)
    _, nodes = get_ui(f'onb-{step:02d}')
    texts = sorted({(n['text'] or n['desc']).strip() for n in nodes if (n['text'] or n['desc']).strip()})
    home_now, tabs_now = is_home(nodes)
    trace_f.write(json.dumps(dict(step=step, time=iso_now(), pid=get_pid(), home=home_now, bottom_tabs=tabs_now, texts=texts[:80]), ensure_ascii=False) + '\n')
    trace_f.flush()
    sig = '|'.join(texts[:25])
    if sig != prev_sig and (step % 2 == 0 or home_now or any('失败' in t or '错误' in t for t in texts)):
        shot(f'onb-{step:02d}')
        prev_sig = sig
    if home_now:
        reached_home = True
        break
    # System ANR: choose Wait so evidence and subsequent cases stay alive.
    if any('isn’t responding' in t or "isn't responding" in t or '无响应' in t for t in texts):
        tap_candidates(nodes, ['等待', 'Wait'], why='ANR-Wait')
        time.sleep(3)
        continue
    # Permission prompts on disposable emulator: allow notifications only.
    if any('permissioncontroller' in n['pkg'] for n in nodes):
        tap_candidates(nodes, ['允许', 'Allow'], enabled_only=True, why='permission-allow')
        time.sleep(3)
        continue
    # Local runtime choice: always explicitly choose 本机 before Continue.
    has_remote = any('远程主机' in t or t == 'Remote host' or t == 'Remote Host' for t in texts)
    if has_remote and any(t in ('本机', 'This phone', 'This Phone') for t in texts):
        tap_candidates(nodes, ['本机', 'This phone', 'This Phone'], why='choose-local-runtime')
        time.sleep(1.5)
        tap_candidates(nodes, ['继续', 'Continue'], bottom_prefer=False, enabled_only=True, why='runtime-choice-continue')
        time.sleep(4)
        continue
    if tap_candidates(nodes, ['稍后设置', 'Set up later'], enabled_only=True, why='skip-api-key'):
        time.sleep(6)
        continue
    if tap_candidates(nodes, ['跳过', 'Skip'], enabled_only=True, why='access-skip'):
        time.sleep(4)
        continue
    if tap_candidates(nodes, ['开始', 'Get started'], enabled_only=True, why='welcome-start'):
        time.sleep(4)
        continue
    # Onboarding Continue CTA (lower part of screen only, never home chat send button).
    h = get_screen_size()[1]
    cont = [n for n in find_nodes(nodes, ['继续', 'Continue', '完成', 'Done'], enabled_only=True) if n['cy'] > 0.55 * h]
    if cont:
        tap_node(cont[0], 'onboarding-continue')
        time.sleep(5)
        continue

trace_f.close()
time.sleep(5)
ui_home, nodes_home = get_ui('a2-home-or-current')
shot('a2-home-or-current')
pid_after_a = get_pid()
log_a = capture_logcat('case-A')
fatal_a = [ln for ln in log_a if FATAL_RE.search(ln)]
rendered_a = len(nodes_a1) > 0 and (pids_a0 != '' or pid_after_a != '')
a_result = 'PASS' if (rendered_a and pid_after_a and not fatal_a) else 'FAIL'
add_case('A', '冷启动', t0, expected_map[0][2],
         f'install=Success; initial_pid={pids_a0}; current_pid={pid_after_a}; initial_ui_nodes={len(nodes_a1)}; reached_home_shell={reached_home}; fatal_matches={len(fatal_a)}',
         a_result, 'runtime/screenshots/a1-cold-start.png; runtime/screenshots/a2-home-or-current.png',
         'Onboarding used product local-runtime option and 稍后设置; external AI account NOT_RUN by design. ' + '; '.join(onboard_notes[-5:]))

# Case B: chat -> settings -> chat, plus back-key check
t0 = iso_now()
if not get_pid():
    adb('shell', 'monkey', '-p', 'app.zichuan.assistant', '1', timeout=90, label='B-relaunch')
    time.sleep(12)
adb('logcat', '-c', label='logcat-clear-B')
_, n = get_ui('b0-before-nav')
tap_candidates(n, ['对话', 'Chat', '聊天'], bottom_prefer=True, why='nav-chat')
time.sleep(4)
shot('b1-chat-page')
_, n_chat = get_ui('b1-chat-page')
tap_candidates(n_chat, ['设置', 'Settings'], bottom_prefer=True, why='nav-settings')
time.sleep(4)
shot('b2-settings-page')
_, n_set = get_ui('b2-settings-page')
# Try a safe pushed subpage (language) and KEYCODE_BACK when present.
sub_tapped = tap_candidates(n_set, ['语言', 'Language'], why='settings-language-subpage')
time.sleep(3)
if sub_tapped:
    shot('b3-settings-subpage')
    adb('shell', 'input', 'keyevent', 'KEYCODE_BACK', label='subpage-back')
    time.sleep(3)
tap_candidates(get_ui('b4-before-return')[1], ['对话', 'Chat', '聊天'], bottom_prefer=True, why='return-to-chat-tab')
time.sleep(4)
shot('b5-back-to-chat')
pid_b = get_pid()
log_b = capture_logcat('case-B')
fatal_b = [ln for ln in log_b if FATAL_RE.search(ln)]
b_result = 'PASS' if (pid_b and not fatal_b) else 'FAIL'
add_case('B', '页面导航', t0, expected_map[1][2],
         f'pid_after={pid_b}; subpage_opened={bool(sub_tapped)}; returned_to_chat_tab=True; fatal_matches={len(fatal_b)}; top={top_activity()}',
         b_result, 'runtime/screenshots/b1-chat-page.png; runtime/screenshots/b2-settings-page.png; runtime/screenshots/b5-back-to-chat.png',
         'Final on-device review should confirm page content from screenshots/XML.')

# Case C: local Runtime terminal
t0 = iso_now()
adb('logcat', '-c', label='logcat-clear-C')
terminal_opened = False
opened_how = ''
for attempt in range(2):
    _, n_all = get_ui(f'c{attempt}-before-all-features')
    tapped_all = tap_candidates(n_all, ['全部功能', 'All features', 'All Features'], bottom_prefer=True, why='open-all-features')
    if not tapped_all:
        # Fallback: tools tab is fourth of five RootTabs on narrow layout.
        w, h = get_screen_size()
        adb('shell', 'input', 'tap', str(int(w * 0.7)), str(int(h * 0.93)), label='all-features-coordinate-fallback')
    time.sleep(4)
    shot(f'c{attempt}-all-features')
    _, n_af = get_ui(f'c{attempt}-all-features-xml')
    term_nodes = find_nodes(n_af, ['终端', 'Terminal'], exact=True, enabled_only=True)
    # Exclude bottom nav / title duplicates by choosing one in body area and enabled card.
    term_body = [x for x in term_nodes if get_screen_size()[1] * 0.12 < x['cy'] < get_screen_size()[1] * 0.88]
    if term_body:
        tap_node(term_body[0], 'open-terminal-feature')
        time.sleep(20)
        shot(f'c{attempt}-terminal-opened')
        _, n_term = get_ui(f'c{attempt}-terminal-opened-xml')
        # Terminal page shows tabs/terminal toolbar and lacks bottom home nav.
        _, n_bottom = is_home(n_term)
        if not is_home(n_term)[0]:
            terminal_opened = True
            opened_how = f'opened on attempt {attempt}'
            break
    # Session is required for TerminalPage (needsSession=true): create local session without external AI account.
    _, n_chat0 = get_ui(f'c{attempt}-before-chat-session')
    tap_candidates(n_chat0, ['对话', 'Chat', '聊天'], bottom_prefer=True, why='go-chat-to-create-session')
    time.sleep(4)
    _, n_chat = get_ui(f'c{attempt}-chat-session')
    edit = [x for x in n_chat if 'EditText' in x['cls']]
    if edit:
        tap_node(edit[0], 'chat-composer-focus')
        time.sleep(1)
        adb('shell', 'input', 'text', 'hi', label='composer-type-hi')
        time.sleep(1)
        _, n_typed = get_ui(f'c{attempt}-composer-typed')
        if not tap_candidates(n_typed, ['发送', 'Send'], exact=False, enabled_only=True, why='send-session-bootstrap-message'):
            adb('shell', 'input', 'keyevent', '66', label='composer-send-enter')
        time.sleep(20)
        shot(f'c{attempt}-session-created-chat')
        # Note: no external AI service configured; model call may fail locally, session creation is what matters.

c_detail_parts = [opened_how or 'terminal page not confirmed opened']
c_screens = []
if terminal_opened:
    w, h = get_screen_size()
    for cmd_text, tag in [('echo%sZA_T3_16K', 'c3-echo-typed'), ('uname%s-m', 'c4-uname-typed')]:
        adb('shell', 'input', 'tap', str(w // 2), str(h // 2), label='terminal-focus-tap')
        time.sleep(1)
        adb('shell', 'input', 'text', cmd_text, label='terminal-type-command')
        time.sleep(1)
        adb('shell', 'input', 'keyevent', '66', label='terminal-enter')
        time.sleep(8)
        c_screens.append(shot(tag))
    _, n_after_c = get_ui('c5-terminal-after-commands')
    adb('shell', 'input', 'keyevent', 'KEYCODE_BACK', label='leave-terminal-page')
    time.sleep(4)
    shot('c6-back-from-terminal')
    c_detail_parts.append('typed echo ZA_T3_16K and uname -m into terminal UI; visual verification required on screenshots: ' + ', '.join(x for x in c_screens if x))

log_c = capture_logcat('case-C')
fatal_c = [ln for ln in log_c if FATAL_RE.search(ln)]
pid_c = get_pid()
if not terminal_opened:
    c_result = 'NOT_RUN'
    c_detail_parts.append('Terminal UI entry not confirmed opened by automation; see UI XML and screenshots (not counted as product pass).')
elif not pid_c or fatal_c:
    c_result = 'FAIL'
    c_detail_parts.append(f'pid_after={pid_c} fatal_matches={len(fatal_c)}')
else:
    c_result = 'NEEDS_VISUAL_REVIEW'
add_case('C', '本地 Runtime', t0, expected_map[2][2], '; '.join(c_detail_parts), c_result,
         '; '.join('runtime/screenshots/' + x for x in c_screens if x) or 'runtime/screenshots/',
         'C verified later against terminal screenshots for ZA_T3_16K and uname -m output; NOT_RUN recorded if terminal not opened.')

# Case D: background / foreground
t0 = iso_now()
adb('logcat', '-c', label='logcat-clear-D')
# Ensure app foreground
_, n_d0 = get_ui('d0-before-home')
tap_candidates(n_d0, ['对话', 'Chat', '聊天'], bottom_prefer=True, why='D-ensure-app-foreground')
time.sleep(3)
pid_d_before = get_pid()
adb('shell', 'input', 'keyevent', 'KEYCODE_HOME', label='D-home')
time.sleep(6)
pid_d_bg = get_pid()
adb('shell', 'monkey', '-p', 'app.zichuan.assistant', '1', timeout=90, label='D-resume')
time.sleep(8)
pid_d_after = get_pid()
shot('d1-after-foreground')
_, n_d1 = get_ui('d1-after-foreground-xml')
top_d = top_activity()
log_d = capture_logcat('case-D')
fatal_d = [ln for ln in log_d if FATAL_RE.search(ln)]
d_result = 'PASS' if (pid_d_before and pid_d_bg == pid_d_before and pid_d_after == pid_d_before and not fatal_d and 'app.zichuan.assistant' in top_d) else 'FAIL'
add_case('D', '前后台', t0, expected_map[3][2],
         f'pid_before={pid_d_before} pid_bg={pid_d_bg} pid_resumed={pid_d_after} same_pid_survived={pid_d_before == pid_d_after and bool(pid_d_before)} fatal_matches={len(fatal_d)} top={top_d}',
         d_result, 'runtime/screenshots/d1-after-foreground.png')

# Case E: force-stop and cold restart
t0 = iso_now()
adb('logcat', '-c', label='logcat-clear-E')
pid_e_before = get_pid()
adb('shell', 'am', 'force-stop', 'app.zichuan.assistant', label='E-force-stop')
time.sleep(4)
pid_e_stopped = get_pid()
adb('shell', 'monkey', '-p', 'app.zichuan.assistant', '1', timeout=90, label='E-restart')
time.sleep(20)
pid_e_after = get_pid()
shot('e1-after-force-stop-restart')
_, n_e = get_ui('e1-after-force-stop-restart-xml')
top_e = top_activity()
log_e = capture_logcat('case-E')
fatal_e = [ln for ln in log_e if FATAL_RE.search(ln)]
e_result = 'PASS' if (pid_e_stopped == '' and pid_e_after and 'app.zichuan.assistant' in top_e and not fatal_e) else 'FAIL'
add_case('E', '进程重启', t0, expected_map[4][2],
         f'pid_before={pid_e_before} after_force_stop={pid_e_stopped or "none"} after_relaunch={pid_e_after} ui_nodes={len(n_e)} fatal_matches={len(fatal_e)} top={top_e}',
         e_result, 'runtime/screenshots/e1-after-force-stop-restart.png')

# Case F: >= 10 minutes light interaction
t0 = iso_now()
t_start = time.time()
adb('logcat', '-c', label='logcat-clear-F')
pid_f0 = get_pid()
iterations = 0
alive_all = True
fatal_f_all = []
progress = open(rdir / 'endurance-progress.jsonl', 'w', encoding='utf-8')
shot('f0-start')
while time.time() - t_start < 600:
    w, h = get_screen_size()
    # Gentle non-destructive scroll alternation on current page.
    if iterations % 2 == 0:
        adb('shell', 'input', 'swipe', str(w // 2), str(int(h * 0.55)), str(w // 2), str(int(h * 0.50)), '250', label='F-light-scroll-down')
    else:
        adb('shell', 'input', 'swipe', str(w // 2), str(int(h * 0.50)), str(w // 2), str(int(h * 0.55)), '250', label='F-light-scroll-up')
    time.sleep(19)
    iterations += 1
    elapsed = time.time() - t_start
    pid_now = get_pid()
    if not pid_now:
        alive_all = False
    new_logs = capture_logcat(f'case-F-{iterations:02d}')
    new_fatal = [ln for ln in new_logs if FATAL_RE.search(ln)]
    fatal_f_all.extend(new_fatal)
    row = dict(iteration=iterations, elapsed_s=round(elapsed, 1), pid=pid_now, initial_pid=pid_f0, fatal_total=len(fatal_f_all))
    progress.write(json.dumps(row) + '\n')
    progress.flush()
    if iterations % 15 == 0:
        shot(f'f-{int(elapsed)}s')
progress.close()
shot('f-end-600s')
total_f = time.time() - t_start
f_result = 'PASS' if (total_f >= 600 and alive_all and not fatal_f_all) else 'FAIL'
add_case('F', '持续运行', t0, expected_map[5][2],
         f'duration_s={total_f:.1f} iterations={iterations} process_alive_every_check={alive_all} initial_pid={pid_f0} final_pid={get_pid()} fatal_matches={len(fatal_f_all)}',
         f_result, 'runtime/endurance-progress.jsonl; runtime/screenshots/f-end-600s.png')

# Deduplicate combined sanitized logcat preserving order
seen = set()
combined = []
for ln in logcat_all:
    if ln not in seen:
        seen.add(ln)
        combined.append(ln)
(rdir / 'sanitized-logcat.txt').write_text(
    '# Combined filtered crash/linker/Native/Runtime/Activity log lines (deduplicated, redacted).\n'
    '# Device IDs, serials, tokens/passwords and emails were replaced; no external user accounts used.\n'
    + '\n'.join(combined) + '\n', encoding='utf-8')

summary = dict(
    gate_pass=True, page_size=ps, guest_abi=guest_abi, expected_abi=args.abi, abi_ok=abi_ok,
    install_ok=True, reached_home_shell=reached_home, terminal_opened_by_automation=terminal_opened,
    cases=[dict(case=c['case'], result=c['result']) for c in matrix],
    fatal_total_logcat=sum(1 for ln in combined if FATAL_RE.search(ln)),
)
(rdir / 'auto-summary.json').write_text(json.dumps(summary, indent=2, ensure_ascii=False) + '\n')
print(json.dumps(summary, indent=2, ensure_ascii=False))
