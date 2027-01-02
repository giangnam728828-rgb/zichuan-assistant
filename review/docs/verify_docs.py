#!/usr/bin/env python3
"""Run from the repository root. No network, index writes, or UI test execution."""
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import urlsplit, unquote
from xml.etree import ElementTree

root = Path.cwd().resolve()
check_repo = sys.argv[1] if len(sys.argv) > 1 else None
os.environ.update(GIT_NO_LAZY_FETCH='1', GIT_ALLOW_PROTOCOL='', GIT_OPTIONAL_LOCKS='0')

def git(*args, at=root):
    return subprocess.check_output(['git', '-C', str(at), *args], text=True)

def check(ok, detail):
    if not ok:
        raise ValueError(detail)

def contains(path, *expected):
    text = Path(path).read_text(encoding='utf-8')
    for s in expected:
        check(s in text, f'{path}: missing {s!r}')
    return text

print('Static document checks only; git HEAD', git('rev-parse', 'HEAD').strip())
matrix = Path('docs/design/CONTRACT-CONFLICT-MATRIX.md')
page, pets, settings = (Path(f'docs/design/{s}.md') for s in ('page-design', 'pets', 'settings-ia'))
assets = Path('ASSETS.md')
history = [Path(f'docs/pets/{s}.md') for s in ('cleanup-followup-2026-12-12', 'DESKTOP_PET_FINAL_IMPLEMENTATION_PLAN', 'DESKTOP_PET_INTEGRATION_PREP', 'DESKTOP_PET_RISK_REGISTER')]
files = [matrix, page, pets, settings, assets, *history]
for platform in ('', 'harmony/'):
    for lang in ('zh', 'en'):
        guide = Path(f'docs/guide/{platform}{lang}/06-pets.md')
        skill = Path(f'app/assets/skills/dsh-go-guide/{platform.replace("/", "-")}{lang}-06-pets.md')
        files.extend([guide, skill])
        check(guide.read_bytes() == skill.read_bytes(), f'{guide} differs from {skill}')
        labels = ('内置的**知川桌宠**', '按包名显示', '不显示', '外观与交互', '不再附带 Deepy') if lang == 'zh' else ('built-in **Zichuan Mascot**', 'pack names', 'None', 'Appearance & interaction', 'no longer bundled')
        text = contains(guide, 'dshgo://open/pets', '<!-- nav: commonSettings,botsPets -->', *labels)
        check(not re.search(r'不附带内置|先导入兼容|导入自己的宠物包后|no built-in pets|Import a compatible pet pack to have', text), str(guide))
        print('MATCH', guide, skill)
for path in history:
    body = contains(path, '历史', '2027-01-02 补注', '唯一内置项', '../design/pets.md', '../design/settings-ia.md')
    original = git('show', 'HEAD:' + str(path))
    check(re.sub(r'^.*2027-01-02 补注.*\n\n?', '', body, flags=re.M) == original, f'history body changed: {path}')
print('History: four annotations only; original snapshots preserved')
contains(page, '普通聊天的分离视口', '溢出且贴底', '末行布局框底边到整个输入列顶边', 'max(32, 6 + 8, 回底键保护区, 宠物抬头空间)', '18 + 直径 44 + 间隔 8', '不是渐隐长度', '安全区', '明暗主题同规则', '顶部对齐', '保留阅读位置')
contains(pets, '唯一内置宠物', 'zichuan-mascot', '换宠物', '读屏标签', '长按菜单预览', 'Android 悬浮宠物', '不展示内部 ID', '不改已选项或隐藏期限', '实际填写', '现代导入包（`user-` 前缀）', '旧兼容清单只显示真实作者', '选「不显示」时也不署名', '不恢复 Deepy')
contains(settings, '本节只规定首页', 'Imported pet', 'None', '展示不改选择、性能默认值或隐藏期限')
contains(assets, '唯一内置宠物', 'Zichuan Mascot', '不得补写', '不恢复 Deepy')
text = contains(matrix, 'max(14, M)', 'max(32, M)', 'M ≤ 14', '14 < M < 32', 'M ≥ 32', '未决范围', 'B4 只规定首页', '内置项同屏可见')
rows = [line.split('|')[1:-1] for line in text.splitlines() if re.match(r'^\| (?:C1/C2|P1)-', line)]
check([r[0].split()[0] for r in rows] == [f'{k}-{n}' for k in ('C1/C2', 'P1') for n in range(1,6)], 'ten questions in order')
for row in rows:
    check(len(row) == 4 and all(s.strip() for s in row) and '](' in row[2] and '/test/' in row[3], row)
print('Matrix: 10 distinct questions, each with rule, evidence and tests')
for lang, folder, labels in [('zh', 'values-zh', ('知川桌宠', '导入的宠物', '不显示')), ('en', 'values', ('Zichuan Mascot', 'Imported pet', 'None'))]:
    arb = json.loads(contains(f'app/lib/l10n/parts/bots_{lang}.arb'))
    check(tuple(arb[k] for k in ('botsPetMascot', 'botsPetImported', 'botsPetNone')) == labels, lang)
    xml = ElementTree.parse(f'app/android/app/src/main/res/{folder}/i18n_strings.xml')
    check(tuple(xml.find(f".//string[@name='{k}']").text for k in ('pet_mascot', 'pet_imported')) == labels[:2], folder)
    for p in (matrix, pets, settings):
        contains(p, *labels)
pack = json.loads(contains('app/assets/pets/zichuan-mascot/pack.json'))
check((pack['id'], pack['name']) == ('zichuan-mascot', '知川桌宠') and all(pack[s] is None for s in ('author', 'license', 'source')), 'pack metadata')
check(re.findall(r'^\s*- (assets/pets/\S+)', contains('app/pubspec.yaml'), re.M) == ['assets/pets/zichuan-mascot/'], 'bundled pet list')
contains('app/lib/pets/pet_prefs.dart', "builtInPets = <String>['zichuan-mascot']")
contains('app/lib/ui/chat/shared/conversation_scroll_engine.dart', 'math.max(math.max(base, jump), headroom)', 'jumpSize = 44.0', 'tail = 8.0')
contains('app/lib/ui/theme/edge_fade.dart', 'defaultBottomTail = 20.0')
contains('app/test/chat/auto_approve_viewport_test.dart', 'autoApproveState()', 'Brightness.values', '32', 'petHeadroomProvider', 'jumpVisible')
contains('app/test/pets/pet_parts_test.dart', 'Zichuan Mascot', 'find.bySemanticsLabel', 'showPetMenu(', 'en_pet_settings_light.png')
print('Source anchors: geometry, manifest, single registry entry, zh/en ARB and Android XML, test assertions')
local = deep = external = 0
for p in files:
    content = contains(p)
    additions = content if p == matrix else '\n'.join(line[1:] for line in git('diff', '--no-ext-diff', '--no-textconv', '-U0', 'HEAD', '--', str(p)).splitlines() if line.startswith('+') and not line.startswith('+++ '))
    check(not re.search(r'ZA-P0-PR5|/root/|/sdcard/|align123|contract-evidence-tests|CONTRACT_(?:UNSPECIFIED|CONFLICT)|项目批准的自有|已批准内置', additions), f'private/stale marker added in {p}')
    for url in re.findall(r'\]\(([^)\s]+)\)', re.sub(r'`[^`\n]*`', '', content)):
        link = urlsplit(url)
        if link.scheme == 'dshgo':
            check(url in {'dshgo://open/pets', 'dshgo://open/phone'}, url)
            deep += 1
        elif link.scheme in ('https', 'http'):
            external += 1
        else:
            dest = (p.parent / unquote(link.path)).resolve() if link.path else p.resolve()
            check(not link.scheme and dest.is_relative_to(root) and dest.exists(), f'{p}: {url}')
            frag = unquote(link.fragment)
            if frag:
                target = contains(dest)
                nums = re.fullmatch(r'L(\d+)(?:-L(\d+))?', frag)
                if nums:
                    check(0 < int(nums[1]) <= int(nums[2] or nums[1]) <= len(target.splitlines()), url)
                else:
                    anchors = {re.sub(r'[^\w -]', '', h.lower()).replace(' ', '-') for h in re.findall(r'^#+ (.+)$', target, re.M)}
                    check(frag in anchors, url)
            local += 1
    if p == matrix:
        check(content.endswith('\n') and all(line == line.rstrip() for line in content.splitlines()), 'new file whitespace')
    print(sha256(p.read_bytes()).hexdigest(), p)
print(f'{len(files)} files: {local} local links (including anchors), {deep} deep links (syntax/allowlist only), {external} external links not fetched')
git('diff', '--check', '--', *map(str, files))
check(not git('diff', '--cached', '--name-only', '--', *map(str, files)), 'staged documents')
print('git diff --check: tracked docs clean; no staged docs')
base, head = re.findall(r'`([a-f0-9]{40})`', text)
contains('tooling/ci/pr5_flutter_base_head_triage.py', base, head)
if check_repo:
    args = ('diff', '--no-ext-diff', '--no-textconv', '-U0', base, head, '--')
    delta = git(*args, 'app/lib/ui/chat/chat_list.dart', 'app/lib/ui/chat/chat_screen.dart', 'app/lib/ui/pets/pet_picker.dart', 'app/lib/l10n/parts/bots_en.arb', at=check_repo)
    for marker in (': widget.bottomInset + AppSpace.sm,', 'math.max(widget.minBottomClearance, widget.bottomInset + AppSpace.sm)', 'minBottomClearance: ConversationScrollEngine.fadeTail', 'petNames[id] ?? pack?.name', 'return l10n.botsPetMascot;', '"botsPetMascot": "Zichuan Mascot"'):
        check(marker in delta, marker)
    for path in ('app/lib/ui/pets/pet_menu.dart', 'app/lib/pets/pet_prefs.dart', 'app/assets/pets/zichuan-mascot/pack.json'):
        before, after = [git('rev-parse', '--verify', rev + ':' + path, at=check_repo).strip() for rev in (base, head)]
        check(before == after, f'{path}: B/H mismatch')
        print('B=H', before, path)
    print('B/H diff: split floor and English label change confirmed', base, head)
else:
    print('Skipped: no separate local clone supplied for B/H object checks')
print('PASS: static documents only; no Flutter, Android, golden or device test run')
