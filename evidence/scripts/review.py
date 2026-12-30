"""Document individually reviewed witnesses (before source lines). Not a generic JS analyser."""
import csv, json, sys, collections
from pathlib import Path
from capture import sha, RUNNER, TARGET, PRODUCER
if not __debug__: raise RuntimeError('Do not use -O')
repo = Path(sys.argv[1]).resolve()
ev = Path(__file__).resolve().parents[1] / 'review'
rt = 'runtime/tests/ohos/'
harness = rt + 'plugin-package-harness.mjs'
producer = rt + 'current-android-targets.py'
H = 'plugin-package-harness.mjs:16–20 resolve(DSH_PREFIX) → load(dsh-app-boot, dsh-plugin-manager) + import(dsh-plugin-manager/lib/typert.host.js)；fixture:116–117 readFile(managerEntry)'
# Each set of line ranges specifies a concrete path from a registered member to a file read.
# T = first test, M = second test, A = child actor. H = static/common harness read, not common() env.
audit = {}
def record(name, mode, script, spans, reason, uses_harness=True):
    key = 'plugin-' + name
    assert key not in audit
    script = 'plugin-' + script
    files = {'T':rt + script + '.test.mjs', 'A':rt + script + '-actor.mjs',
             'M':rt + 'plugin-market-capabilities.test.mjs'}
    refs = {files[s[0]]:s[2:] for s in spans.split()}
    if uses_harness: refs[harness] = '1-2,14,16-20,30-33,49-50,96-98,116-123,133-136'
    audit[key] = (mode, refs, reason, uses_harness)
record('effect-dispose','strict','effect-dispose','T:6-10,97-100',
       'T:6 静态导入 H，:7 toolSource 辅助；:9–10 顶层 Context 直接 import DSH_PREFIX 下 cordis；:100 HMR fixture。')
record('generation-reinstall','strict','generation-reinstall','T:5,9-13,22,52,72',
       'T:5,10 的归档/工具夹具不是依赖依据；:9 静态 H；:13 import HostContext 从目标 cordis，:22,52,72 三条 fixture 路径。')
record('hmr-remove-failure','plain','hmr-remove-failure','T:7-17,24-30 A:4,15-21',
       'T:7–17 Linux 父进程对 terminal/zero/healthy 分别 spawn Node（jitless、meta-resolve、sim preload），继承 DSH_PREFIX，设 OH 平台并清空报告；A:4 静态 H，:20–21 HMR fixture。T:28 prlimit 只调文件限制。')
record('hmr-restart','plain','hmr-restart','T:9-11,17-21 A:5-8,12-13,27-33',
       'T:9–10,17–19 spawnSync 两个 jitless + sim 子进程，透传 DSH_PREFIX，追加 HMR_STATE、OH 平台并清空报告；A:5 静态 H，update:12 建 fixture，boot:27–31 再读 DSH anchor 与 dsh-app-boot。')
record('hmr-update','strict','hmr-update','T:5-9,42-45',
       'T:5 静态 H；:7–8 bad-archive/cancelled/success 和 :42–45 removal 均调用 HMR fixture；H:119–123,133–136 还用目标 HMR 入口与 DSH anchor。')
record('hmr-write-failure','plain','hmr-write-failure','T:7-17,28-30 A:5,29-30,35-39,65-69',
       'T:7–17 Linux 父进程 spawn 四种 actor（direct/list-versions/load-profile/healthy；jitless、meta-resolve、sim），继承 DSH_PREFIX，设 OH 平台并清空报告；A:5 静态 H，:35–39 fixture；load-profile:65–69 另读 dsh-app-boot 与 DSH anchor。prlimit 不提供前缀。')
for mode in ('sim','strict'):
    flags = 'sim preload，未加 --jitless' if mode == 'sim' else '--jitless + sim preload'
    record('installer-'+mode,mode,'installer','T:10-17,55-57,67-68',
           f'R:1340–1342 动态 {mode}，{flags}；T:10–13 引入 resolution、store、installer；:15–17 在任何子测试前 resolve(DSH_PREFIX) 并 import cordis 与 dsh-app-boot，:55–57 用 DSH anchor 加载目录。',False)
    record('linkless-resolution-'+mode,mode,'linkless-resolution','T:8-16,92-94,139-146,152-158,181-191',
           f'R:1340,1343–1344 动态 {mode}，{flags}；T:9–10 store/resolution；:13–16 顶层 DSH_PREFIX → dsh-app-boot、cordis，:92–94 DSH anchor。:139–158,181–191 生成 worker.mjs / nested-worker.mjs，导入 plugins/preload；子 Worker 的条件覆盖不改变父读取。',False)
record('internal-workers','strict','internal-workers','T:8,13-18,23-26,37-39,55-65,68-79,109-117,139-147',
       'T:8 VirtualSubprocessRuntime；:14–18 主线程 resolve(DSH_PREFIX) 后 Promise.all 导入 cordis/dsh-app-boot/dsh-subprocess；:60–64 用 DSH anchor。:24–26,38,55–56,68–79,109–117,139–147 的 bash/rg/node、descendant 和普通 Worker 清理或继承注册，不撤销主线程读取。额外预载 plugins 与 node-worker。',False)
record('linkless-worker','strict','linkless-worker','T:9-10,24-29,35-38,44-46,58-61,71-77',
       'T:9 静态 H，:10 工具夹具，:44–46 安装内嵌 worker.mjs；:59–60 给 Worker 传 DSH_PREFIX 下 cordis URL，:35 运行 import(workerData.hostCordis) 比对 peer，:71–77 两代均调用；另预载 plugins/preload。')
record('locale-bom','strict','locale-bom','T:6,13-17,28-31',
       'T:6 静态 H，:13–15 plain/single BOM 归档用 HMR fixture；:31 从 DSH_PREFIX 下 dsh-app-boot 导入 readPluginMeta。归档不是目标包的替代品。')
record('market-capabilities-native','plain','market-capabilities','T:5-11,37-39,48-53',
       'T:5 静态 H 在 :9 平台选择前执行，:6 另从源码 DSH_PLUGIN_CAPABILITIES_MODULE 加载 snapshot；原生 :48–53 fixture(requireOhos:false) 仍读 manager。不可把 OH 分支 :39 算作本模式证据。')
record('package-lifecycle','strict','package-lifecycle','T:6-10,23 M:5-11,27-28,37-39',
       '两个成员：T:6,9 静态 H 及 fixture，:23 runInstalledTool → H:30–33 读 cordis 等；M:5–11 同一 H，加载 capabilities 并走 OH，:38–39 import 目标 cordis。共享模块缓存不影响整组消费。')
record('profile-recovery','plain','profile-recovery','T:10-19,26-31 A:7-15,20-24,65-69,78-80',
       'T:10–15,19,26–31 spawnSync jitless + sim，显式传 DSH_PREFIX、OH 平台、crash state，清空报告。R:269–272 过滤宿主 DSH_*，extra 未设 STAGE_PREFIX，crash/active-read 回落目标；directory-load/named-load/reset 另显式传目标。A:7 静态 H；:9–15 backend 源码与目标 boot/anchor；reset:66–68 readdir 并导入目标 dsh/lib/profile-boot-*.js。')
record('registry-fallback','strict','registry-fallback','T:6-17,37,42',
       'T:6 静态 H；:7–10 DISPATCHER_MODULE 未设，回落源码 net/dispatcher；:12–17 四个模式均用 fixture。:42 从 DSH_PLUGIN_BACKEND_MODULE 相邻位置读 registry.mjs 是源码，不是目标依据；目标读在 H。')
record('write-failure','plain','write-failure','T:7-17,28-30 A:10-13,37-40,64,73,77-82',
       'T:7–17 Linux 父进程 spawn 两种 actor（jitless、meta-resolve、sim），透传 DSH_PREFIX，设 OH 平台并清空报告。A:10–13 默认源码 store；manager-rollback:37–39 动态 import H，:64,73 runInstalledTool；commit-marker:77–82 单独走 store，不靠它判读。任一注册分支消费即需要组边。')

source = list(csv.DictReader((ev/'other-helper-scope.csv').open()))
known = {'plugin-generation-boundaries-' + m for m in ('strict','plain')}
assert len(source) == len({r['label'] for r in source}) == 20
assert {r['label'] for r in source} - known == set(audit) and len(audit)==18
plan = json.loads((ev/'observed-before.json').read_text())['rows']
index = {r['label']:r for r in plan}
assert {r['label'] for r in plan if 'helper' in r} == set(audit) | known
assert set(index['ohos-test-helpers']['needs']) == {PRODUCER}
excerpts = collections.defaultdict(dict)
def cite(path, spans):
    lines = (repo/path).read_text().splitlines()
    for part in spans.split(','):
        ends = part.split('-')
        for i in range(int(ends[0]),int(ends[-1])+1): excerpts[path][i] = lines[i-1]
    return path + ':' + spans
cite(RUNNER,'269-272,284-291,298-315,410-411,416-453,499-503,629-640,1297-1311,1335-1366')
cite(producer,'144-151,180-187')
cite('runtime/ohos/sim/preload.mjs','10-12,61-65')
cite('runtime/ohos/plugins/preload.mjs','1-30')
rows=[]
for src in source:
    label=src['label']; r=index[label]
    assert src['planSHA256']=='d4c2ee2c241eb698775e9fbc4aedbf4b0dda4e6dc3d0f383cd5c49eef88dee30'
    assert int(src['headLine'])==r['site'] and src['headNeeds'].split(';')==r['needs'] and src['mode']==r['mode']
    for field, key in [('argv','argv'),('effectiveOverrides','env'),('common','common')]:
        assert json.loads(src[field])==r[key],(label,key)
    if label in known: continue
    mode, refs, reason, h = audit[label]
    assert mode == r['mode'] and not r['host_links']
    assert [p for p in refs if p.endswith('.test.mjs')]==r['explicitTests']
    assert r['tests']==sorted(r['explicitTests'])
    assert r['extra']['DSH_PREFIX']==r['env']['DSH_PREFIX']==TARGET and 'DSH_PREFIX' not in r['common']
    assert 'DSH_PLUGIN_STAGE_PREFIX' not in r['effectiveKnownEnv']
    assert PRODUCER not in r['needs'] and 'ohos-test-helpers' in r['needs']
    refs_text = ' ; '.join(cite(f,spans) for f,spans in refs.items())
    if h:
        assert any('plugin-package-harness.mjs' in line for path in refs if path!=harness for line in excerpts[path].values())
    else:
        assert any('process.env.DSH_PREFIX' in line for line in excerpts[r['explicitTests'][0]].values())
    enc = lambda d: json.dumps(d, ensure_ascii=False, sort_keys=True)
    rows.append(dict(label=label,mode=mode,registration=RUNNER+':'+str(r['site']),call=r['call'].replace('\n',' '),
        entrypoints=enc(r['explicitTests']),imports=enc(r['imports']),cwd=r['cwd'],argv=enc(r['argv']),
        common=enc(r['common']),extra_helper=r['helper'],extra=enc(r['extra']),env_callback=enc(r['env']),
        effective_known_env=enc(r['effectiveKnownEnv']),evidence=refs_text,read_path=reason,
        harness_read=H if h else '不依赖 H 判定',target=TARGET+'/node_modules/@deepseek-ai/',
        reads_target='YES',needs_before=enc(r['needs']),direct_before='NO',via_helper='YES',verdict='KEEP'))
with (ev/'review-18.csv').open('w', newline='',encoding='utf-8-sig') as handle:
    w=csv.DictWriter(handle,fieldnames=list(rows[0]));w.writeheader();w.writerows(rows)
with (ev/'witnesses.txt').open('w') as out:
    for f,lines in sorted(excerpts.items()):
        print('\n###',f,sha(repo/f),file=out)
        for i,s in sorted(lines.items()): print(f'{i:4}: {s}',file=out)
with (ev/'witnesses.sha256').open('w') as out:
    for f in sorted(excerpts): print(sha(repo/f),f,sep='  ',file=out)
with (ev/'review-18.md').open('w') as out:
    print('''# 18 组语义审查｜固定 Head 5b2a7e0，修改前

20 个候选按 label 排除主管已定的 boundaries 两模式；其余 18 组均有读取证据，均没有直接边。KEEP 表示必须有边（本次新增），不是保留已有边。REMOVE 0，UNRESOLVED 0。以下是注册与源码证据，不是执行产品的跟踪日志。

R = tooling/ohos/run-gates.py。R:629 → runtime/tests/ohos/current-android-targets.py:144–151,180–187 创建并处理目标；R:503,1297–1301,1335–1339 把目标作为 extra.DSH_PREFIX；R:416–453 先 common，再加 sim/strict 变量，最后合并 extra。sim 预载设 OH 平台，strict 另加 --jitless，plain 父进程不带模拟预载。R:630–640 的 ohos-test-helpers 另有传递阻断，非直接声明。T 是该组第一个 .test.mjs，M 为第二成员，A 是同名 -actor.mjs，均在 runtime/tests/ohos。H = '''+H+'''。上述目标包相对 <OUT>/targets/ohos-prefix/node_modules/@deepseek-ai/，入口通常是 <包名>/lib/index.js，DSH anchor 是 dsh/package.json。

每行精确路径、注册表达式、所有 argv、测试成员、common、extra、合并 env、旧 needs 见 [CSV](<review-18.csv>)。变量及路径是原注册回调现场求值，<SRC>/<OUT>/<IN> 是源码、输出、配置输入的占位根，不是实际安装。effective_known_env 另按 R:269–272,305–313 列出确定的进程设置，不采集宿主继承值。原行号与摘要见[证据摘录](<witnesses.txt>)。不根据变量注入判读，不声称逐个测试在本机运行成功。

|label|R 行 / mode|读取链（T=首成员）|旧直接边|结论|
|---|---|---|---|---|''',file=out)
    for row in rows:
        print('|{label}|{site} / {mode}|{read_path}|无|KEEP|'.format(site=row['registration'].split(':')[-1],**row),file=out)
print('B rows verified:',len(source),'excluded:',sorted(known),'reviewed:',len(rows),'distinct source files:',len(excerpts))
print(collections.Counter(r['verdict'] for r in rows),collections.Counter(r['mode'] for r in rows))
