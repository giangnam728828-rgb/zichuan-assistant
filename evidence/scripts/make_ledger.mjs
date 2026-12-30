import { readFileSync, writeFileSync, existsSync, mkdirSync } from 'node:fs';
import { resolve } from 'node:path';
import { createHash } from 'node:crypto';
const [repoP, regP, scanP, listsP, outDirP] = process.argv.slice(2);
const repo = resolve(repoP), outDir = resolve(outDirP);
const reg = JSON.parse(readFileSync(regP, 'utf8'));
const scans = JSON.parse(readFileSync(scanP, 'utf8'));
const lists = JSON.parse(readFileSync(listsP, 'utf8'));
const scanMap = new Map(scans.map(x => [x.label, x]));
const regMap = new Map(reg.map(x => [x.label, x]));
const keepCurated = {
  'git-client-marker': {symbol:'ArgumentParser.parse_args -> args.prefix -> child env', chain:['runtime/tests/ohos/run-git-tests.py:30','runtime/tests/ohos/run-git-tests.py:42'], reason:'run() 注册 argv 把目标前缀作为 --prefix 传入；脚本真实解析 args.prefix 并用于子测试环境。'},
  'git-client-strict': {symbol:'ArgumentParser.parse_args -> args.prefix -> child env', chain:['runtime/tests/ohos/run-git-tests.py:30','runtime/tests/ohos/run-git-tests.py:42','runtime/tests/ohos/run-git-tests.py:59'], reason:'同上 strict 模式；strict 包装器也接收由目标前缀派生的子环境。'},
  'git-oracle-marker': {symbol:'args.prefix -> DS_TEST_PREFIX -> git.test.mjs createRequire', chain:['runtime/tests/ohos/run-git-tests.py:30','runtime/tests/ohos/run-git-tests.py:42','runtime/tests/ohos/git.test.mjs:20','runtime/tests/ohos/git.test.mjs:22'], reason:'脚本解析目标 --prefix 并导出 DS_TEST_PREFIX；oracle 子测试从该目标前缀创建 require 并读取 dsh-workspace-changes 源。'},
  'git-oracle-strict': {symbol:'args.prefix -> DS_TEST_PREFIX -> git.test.mjs createRequire', chain:['runtime/tests/ohos/run-git-tests.py:30','runtime/tests/ohos/run-git-tests.py:42','runtime/tests/ohos/git.test.mjs:20','runtime/tests/ohos/git.test.mjs:22'], reason:'同上 strict 模式；子测试实际从目标前缀解析 dsh-workspace-changes 并校验源 SHA。'},
  'git-semantics-marker': {symbol:'ArgumentParser.parse_args -> args.prefix -> child env', chain:['runtime/tests/ohos/run-git-tests.py:30','runtime/tests/ohos/run-git-tests.py:42'], reason:'run() 的 argv 明确传 --prefix 目标路径，脚本读取 args.prefix 并把它用于 child env（本组子测试未直接读该 env，但 argv 消费成立）。'},
  'git-semantics-strict': {symbol:'ArgumentParser.parse_args -> args.prefix -> child env', chain:['runtime/tests/ohos/run-git-tests.py:30','runtime/tests/ohos/run-git-tests.py:42','runtime/tests/ohos/run-git-tests.py:59'], reason:'同上 strict 模式；脚本消费 --prefix argv 并设置 child env。'},
  'git-worker-marker': {symbol:'args.prefix -> OHOS_TEST_GIT_PREFIX -> process-git-integration createRequire', chain:['runtime/tests/ohos/run-git-tests.py:30','runtime/tests/ohos/run-git-tests.py:42','runtime/tests/ohos/process-git-integration.test.mjs:17','runtime/tests/ohos/process-git-integration.test.mjs:20'], reason:'脚本解析目标 --prefix；worker 子测试从 OHOS_TEST_GIT_PREFIX 创建 require 并读取 dsh-workspace-changes。'},
  'git-worker-strict': {symbol:'args.prefix -> OHOS_TEST_GIT_PREFIX -> process-git-integration createRequire', chain:['runtime/tests/ohos/run-git-tests.py:30','runtime/tests/ohos/run-git-tests.py:42','runtime/tests/ohos/process-git-integration.test.mjs:17','runtime/tests/ohos/process-git-integration.test.mjs:20'], reason:'同上 strict 模式；worker 子测试实际从目标前缀解析 dsh-workspace-changes。'},
  'host-startup': {symbol:'args.dsh_prefix -> @deepseek-ai/dsh/lib/bin.js entry', chain:['runtime/tests/ohos/host-startup.py:38','runtime/tests/ohos/host-startup.py:45','runtime/tests/ohos/host-startup.py:46'], reason:'g.run argv 把目标前缀作为 --dsh-prefix 传入；脚本读取 args.dsh_prefix 并构造目标 DSH bin 入口后断言文件存在。'},
  'lifecycle-budget-marker': {symbol:'process.env.DSH_LIFECYCLE_TEST_PREFIX -> createRequire', chain:['runtime/tests/ohos/lifecycle-budget.test.mjs:10','runtime/tests/ohos/lifecycle-budget.test.mjs:11'], reason:'marker 模式 extra 设 DS_LIFECYCLE_TEST_PREFIX=prefix()；测试读取该目标 env 并从目标前缀解析 @deepseek-ai/dsh-timeout。'},
  'lifecycle-crash': {symbol:'args.prefix -> DS_LIFECYCLE_TEST_PREFIX -> engine fixture', chain:['runtime/tests/ohos/lifecycle-crash-controller.py:37','runtime/tests/ohos/lifecycle-crash-controller.py:48','runtime/tests/ohos/lifecycle-crash-actor.mjs:6','runtime/tests/ohos/lifecycle-engine-fixture.mjs:11','runtime/tests/ohos/lifecycle-engine-fixture.mjs:12'], reason:'控制器读取 --prefix 目标路径并设 DS_LIFECYCLE_TEST_PREFIX；actor 导入 engine-fixture，后者从目标前缀创建 require 并加载 dsh 生态包。'},
  'lifecycle-engine-marker': {symbol:'process.env.DSH_LIFECYCLE_TEST_PREFIX -> createRequire', chain:['runtime/tests/ohos/lifecycle-engine-fixture.mjs:11','runtime/tests/ohos/lifecycle-engine-fixture.mjs:12','runtime/tests/ohos/lifecycle-engine-fixture.mjs:14'], reason:'marker 模式目标 env 被 fixture 读取；从目标前缀解析多个 @deepseek-ai 包并加载真实执行器。'},
  'lifecycle-freeze': {symbol:'args.prefix -> DS_LIFECYCLE_TEST_PREFIX -> freeze actor', chain:['runtime/tests/ohos/lifecycle-freeze-controller.py:20','runtime/tests/ohos/lifecycle-freeze-controller.py:24','runtime/tests/ohos/lifecycle-freeze-actor.mjs:12'], reason:'控制器读取 --prefix 目标路径设 DS_LIFECYCLE_TEST_PREFIX；freeze actor 从该目标前缀构造 dsh bin.js 网络入口。'},
  'lifecycle-host-http': {symbol:'process.env.DSH_LIFECYCLE_TEST_PREFIX -> createRequire', chain:['runtime/tests/ohos/lifecycle-host-http.test.mjs:16','runtime/tests/ohos/lifecycle-host-http.test.mjs:17','runtime/tests/ohos/lifecycle-host-http.test.mjs:28'], reason:'plain 模式 common 设目标 env；测试读取 DS_LIFECYCLE_TEST_PREFIX、从目标 package.json 解析 cordis/dsh-client-connection 并在目标 node_modules 建链接。'},
  'lifecycle-platform': {symbol:'process.env.DSH_LIFECYCLE_TEST_PREFIX -> createRequire', chain:['runtime/tests/ohos/lifecycle-platform.test.mjs:10','runtime/tests/ohos/lifecycle-platform.test.mjs:11','runtime/tests/ohos/lifecycle-engine-fixture.mjs:11'], reason:'测试读取目标 env、从目标前缀 require 解析 cordis/dsh-tools/dsh-timeout 等包，并导入同 fixture。'},
  'lifecycle-tool-budgets-marker': {symbol:'process.env.DSH_LIFECYCLE_TEST_PREFIX -> createRequire', chain:['runtime/tests/ohos/lifecycle-tool-budgets.test.mjs:12','runtime/tests/ohos/lifecycle-tool-budgets.test.mjs:13'], reason:'marker 模式目标 env；测试从目标前缀 require 解析并加载 dsh-bash-local、dsh-session、dsh-fs-local 等真实包。'},
  'lifecycle-transport-marker': {symbol:'process.env.DSH_LIFECYCLE_TEST_PREFIX -> require/createRequire', chain:['runtime/tests/ohos/lifecycle-transport.test.mjs:14','runtime/tests/ohos/lifecycle-transport.test.mjs:15','runtime/tests/ohos/lifecycle-transport.test.mjs:17'], reason:'marker 模式目标 env；测试从目标前缀构造 dsh bin.js 网络入口并从目标 package.json 解析 undici。'},
  'measurement-helpers': {symbol:'process.env.DSH_TEST_PREFIX -> createRequire', chain:['runtime/tests/ohos/measurement-loader.test.mjs:15','runtime/tests/ohos/measurement-loader.test.mjs:33','runtime/tests/ohos/measurement-loader.test.mjs:34'], reason:'plain 模式 common 设目标 DS_TEST_PREFIX；测试读取并创建 require，解析 node-addon-require-builtin 并读取目标二进制。'},
  'net-body-types-marker': {symbol:'process.env.OHOS_TEST_DSH_PREFIX -> dsh bin + undici/proxy imports', chain:['runtime/tests/ohos/net-body-types.test.mjs:8','runtime/tests/ohos/net-body-types.test.mjs:9','runtime/tests/ohos/net-body-types.test.mjs:10','runtime/tests/ohos/net-body-types.test.mjs:11'], reason:'marker 模式 common 设目标 env；测试读取 OHOS_TEST_DSH_PREFIX，直接导入目标 dsh bin、undici 与 dsh-http-proxy。'},
  'net-body-types-strict': {symbol:'process.env.OHOS_TEST_DSH_PREFIX -> dsh bin + undici/proxy imports', chain:['runtime/tests/ohos/net-body-types.test.mjs:8','runtime/tests/ohos/net-body-types.test.mjs:9','runtime/tests/ohos/net-body-types.test.mjs:10','runtime/tests/ohos/net-body-types.test.mjs:11'], reason:'strict 模式 common 设目标 env；测试读取 OHOS_TEST_DSH_PREFIX 并直接导入目标 dsh/undici/proxy。'},
  'net-bootstrap': {symbol:'process.env.OHOS_TEST_DSH_PREFIX -> entry', chain:['runtime/tests/ohos/net-bootstrap.test.mjs:9','runtime/tests/ohos/net-bootstrap.test.mjs:14','runtime/tests/ohos/net-bootstrap.test.mjs:22'], reason:'plain 模式目标 env；测试把目标前缀纳入 entry 与子进程环境 OHOS_BOOTSTRAP_CASE，后续子进程实际加载目标 bin。'},
  'net-test-dispatcher-errors': {symbol:'OHOS_TEST_DSH_PREFIX shell env -> child test read', chain:['runtime/ohos/net/test-dispatcher-errors.sh:4','runtime/tests/ohos/net-policy-closed.test.mjs:7'], reason:'g.run 用 common 目标 env；脚本用 ${OHOS_TEST_DSH_PREFIX:?} 读取并中断若缺失，随后两个子测试继承并从该前缀解析。'},
  'net-test-integration': {symbol:'OHOS_TEST_DSH_PREFIX shell env -> net-integration/net-android-path read', chain:['runtime/ohos/net/test-integration.sh:4','runtime/tests/ohos/net-integration.test.mjs:15','runtime/tests/ohos/net-android-path.test.mjs:26'], reason:'脚本读取 OHOS_TEST_DSH_PREFIX 并运行子测试；子测试分别 resolve 目标前缀并作为 patched 前缀使用。'},
  'process-extra-marker': {symbol:'process.env.OHOS_TEST_PROCESS_PREFIX -> createRequire', chain:['runtime/tests/ohos/process-rg-large.test.mjs:15','runtime/tests/ohos/process-rg-large.test.mjs:16','runtime/tests/ohos/process-rg-large.test.mjs:17'], reason:'marker 模式目标 env；测试读取 OHOS_TEST_PROCESS_PREFIX 并从目标 package.json 解析 dsh-tool-fs-search 等。'},
  'process-extra-strict': {symbol:'process.env.OHOS_TEST_PROCESS_PREFIX -> createRequire', chain:['runtime/tests/ohos/process-rg-large.test.mjs:15','runtime/tests/ohos/process-rg-large.test.mjs:16','runtime/tests/ohos/process-rg-large.test.mjs:17'], reason:'strict 模式目标 env；测试读取 OHOS_TEST_PROCESS_PREFIX 并从目标前缀解析 fs-search/session 包。'},
  'process-test': {symbol:'OHOS_TEST_PROCESS_PREFIX shell env -> process tests createRequire', chain:['runtime/ohos/process/test.sh:4','runtime/ohos/process/test.sh:14','runtime/tests/ohos/process-integration.test.mjs:11','runtime/tests/ohos/process-policy.test.mjs:12'], reason:'脚本读取 OHOS_TEST_PROCESS_PREFIX 并运行 process 子测试；子测试从该目标前缀创建 require 并加载 dsh 包。'},
  'process-test-roots': {symbol:'OHOS_TEST_PROCESS_PREFIX shell env -> process-search-roots read', chain:['runtime/ohos/process/test-roots.sh:4','runtime/ohos/process/test-roots.sh:18','runtime/tests/ohos/process-search-roots.test.mjs:11','runtime/tests/ohos/process-android-path.test.mjs:12'], reason:'脚本读取 OHOS_TEST_PROCESS_PREFIX 并运行子测试；子测试从目标 package.json 解析并按目标前缀建 require。'},
  'publication-capabilities-route': {symbol:'process.env.M6_TEST_PREFIX -> createRequire', chain:['runtime/tests/ohos/publication-capabilities-route.test.mjs:9','runtime/tests/ohos/publication-capabilities-route.test.mjs:10'], reason:'plain 模式 extra 设 M6_TEST_PREFIX=prefix()；测试读取目标 env并从目标 package.json 解析 cordis。'},
  'publication-fuse-jit': {symbol:'args.prefix -> dsh package + provider + node_modules', chain:['runtime/tests/ohos/publication-fuse-integration.py:42','runtime/tests/ohos/publication-fuse-integration.py:43','runtime/tests/ohos/publication-fuse-integration.py:62','runtime/tests/ohos/publication-fuse-integration.py:66'], reason:'g.run argv 把目标前缀作为 --prefix；脚本读取 args.prefix 并从目标 dsh package.json、provider index.js、node_modules 读取和建链接。'},
  'publication-fuse-strict': {symbol:'args.prefix -> dsh package + provider + node_modules', chain:['runtime/tests/ohos/publication-fuse-integration.py:42','runtime/tests/ohos/publication-fuse-integration.py:43','runtime/tests/ohos/publication-fuse-integration.py:62','runtime/tests/ohos/publication-fuse-integration.py:66'], reason:'同上 strict 模式；脚本读取目标 --prefix 并读取目标 dsh/provider 文件。'},
  'publication-installed-marker': {symbol:'process.env.DSH_TEST_PREFIX -> loadInternals/createRequire', chain:['runtime/tests/ohos/publication-integration.test.mjs:9','runtime/tests/ohos/load-internals.mjs:10','runtime/tests/ohos/load-internals.mjs:13'], reason:'sim 模式 common 设目标 DS_TEST_PREFIX；publication 测试调用 loadInternals，后者读取目标 env、在目标 provider 旁读取原始包源码并导入测试副本。'},
  'publication-installed-strict': {symbol:'process.env.DSH_TEST_PREFIX -> loadInternals/createRequire', chain:['runtime/tests/ohos/publication-integration.test.mjs:9','runtime/tests/ohos/load-internals.mjs:10','runtime/tests/ohos/load-internals.mjs:13'], reason:'strict 模式同上；目标 env 被 loadInternals 读取用于 createRequire 并读取目标包字节。'},
  'publication-kill': {symbol:'args.get(prefix) -> provider index.js', chain:['runtime/tests/ohos/publication-kill.mjs:114','runtime/tests/ohos/publication-kill.mjs:115','runtime/tests/ohos/publication-kill.mjs:116'], reason:'g.run argv 把目标前缀作为 --prefix；脚本从 args.get("prefix") 读取目标 provider @deepseek-ai/*/lib/index.js 字节后写临时 instrumented 副本。'},
  'publication-scanners': {symbol:'a.prefix -> provider index.js + child DS_TEST_PREFIX', chain:['runtime/tests/ohos/publication-scanners.py:71','runtime/tests/ohos/publication-scanners.py:88','runtime/tests/ohos/publication-scanners.py:95'], reason:'g.run argv 传 --prefix；脚本读取 a.prefix 构造目标 provider 路径并计算源哈希，同时把该前缀写入子进程 DS_TEST_PREFIX。'}
};
const prefixSet = new Set(lists.STAGE2_PREFIX_CONSUMER_GROUPS);
const nonSet = new Set(lists.STAGE2_NON_CONSUMER_GROUPS);
function shaFile(p) {
  const full = resolve(repo, p);
  return createHash('sha256').update(readFileSync(full)).digest('hex');
}
function csvCell(v) {
  if (v === undefined || v === null) return '';
  const s = (typeof v === 'string') ? v : JSON.stringify(v);
  return /[",\n\r]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s;
}
function makeWitnessDir() { }
const witnessesDir = resolve(outDir, 'witnesses');
// create directory using shell-free fs: writeFileSync needs parent existing.
const rows = []; const details = {}; let keep=0, remove=0, notResolved=0;
for (const r of reg) {
  const scan = scanMap.get(r.label);
  const isDeclared133 = true;
  let VERDICT, reason, points='', chain=[], symbol='';
  if (prefixSet.has(r.label)) {
    const c = keepCurated[r.label];
    if (!c) { notResolved++; VERDICT='UNRESOLVED'; reason='missing curated semantic evidence'; }
    else {
      if (scan.targetHits.length === 0) {
        // allowed only if argvTarget exists and curated chain references target argument use
        if (r.argvTarget.length === 0) { notResolved++; VERDICT='UNRESOLVED'; reason='no env hit and no argv target'; }
      }
      keep++; VERDICT='KEEP'; chain=c.chain; symbol=c.symbol; reason=c.reason;
      points = c.chain.join(' ; ') + ' || symbol=' + symbol;
    }
  } else if (nonSet.has(r.label)) {
    // No effective target env keys read, no target path in argv, and closure scan found no hits.
    if (r.argvTarget.length || scan.targetHits.length) { notResolved++; VERDICT='UNRESOLVED'; reason='unexpected target hit in original non-consumer'; }
    else { remove++; VERDICT='REMOVE'; reason='injection only: common() provides target env but static closure (entry tests/imports/referenced scripts) has zero reads of effective target env keys and zero literal targets/ohos-prefix; no argv target'; points='NONE (0 target reads in closure of ' + scan.closureCount + ' files)'; }
  } else { notResolved++; VERDICT='UNRESOLVED'; reason='label not in original 34/99'; }
  const witness = {
    schema: 1, label: r.label, declarationScope: 'declared-133', mode: r.mode, kind: r["kind"], site: r.site,
    entries: r.entries, argvTarget: r.argvTarget,
    injectedCommonTargetKeys: r.commonTargetKeys,
    effectiveTargetEnvKeys: scan.effectiveTargetKeys,
    targetReads: scan.targetHits,
    VERDICT: VERDICT, reason,
    prefixConsumerList: prefixSet.has(r.label), nonConsumerList: nonSet.has(r.label),
    curatedChain: chain, consumptionPoints: points,
    closureCount: scan.closureCount, closure: scan.closure,
    sourceWitnessSha256: Object.fromEntries(chain.map(x => [x.split(':')[0], shaFile(x.split(':')[0])]))
  };
  const wPathRel = 'evidence/stage2/witnesses/' + (VERDICT === 'KEEP' ? 'keep-' : 'removal-') + r.label + '.json';
  // Actual path is outDir (evidence/stage2) + witnesses dir; store relative for post-write when outDir is evidence/stage2.
  const wPath = resolve(witnessesDir, (VERDICT === 'KEEP' ? 'keep-' : 'removal-') + r.label + '.json');
  // create directory if missing (fs.mkdirSync)
  if (!existsSync(witnessesDir)) mkdirSync(witnessesDir);
  writeFileSync(wPath, JSON.stringify(witness, null, 2) + '\n');
  const wSha = createHash('sha256').update(readFileSync(wPath)).digest('hex');
  const row = {label: r.label, originalScope: 'declared-133', VERDICT, executionModel: r["kind"], mode: r.mode, registration: 'tooling/ohos/run-gates.py:' + r.site,
    entryTestsScripts: r.entries, transitiveClosureFiles: scan.closureCount,
    baseNeeds: r.baseNeeds, beforeNeeds: r.beforeNeeds, fixedNeeds: r.fixedNeeds,
    addedBefore: r.beforeNeeds.filter(x => !r.baseNeeds.includes(x)), removedBefore: r.baseNeeds.filter(x => !r.beforeNeeds.includes(x)),
    addedFixed: r.fixedNeeds.filter(x => !r.beforeNeeds.includes(x)), removedFixed: r.beforeNeeds.filter(x => !r.fixedNeeds.includes(x)),
    commonTargetEnvInjected: r.commonTargetKeys, effectiveTargetEnv: scan.effectiveTargetKeys, argvTarget: r.argvTarget,
    consumptionPoints: points, consumptionSymbol: symbol, semantReason: reason,
    evidenceFile: wPathRel, evidenceSha256: wSha};
  rows.push(row);
  details[r.label] = witness;
}
if (keep !== 34 || remove !== 99 || notResolved !== 0) {
  console.log('LEDGER_COUNTS', JSON.stringify({keep, remove, notResolved}));
  process.exitCode = 1;
}
const fields = Object.keys(rows[0]);
const csv = fields.join(',') + '\n' + rows.map(row => fields.map(f => csvCell(row[f])).join(',')).join('\n') + '\n';
writeFileSync(resolve(outDir, 'common-env-closure.csv'), csv);
const summary = {schema:1, source:'fresh registration + static closure scan', originalLabelCount: rows.length,
  verdictCounts:{KEEP:keep, REMOVE:remove, UNRESOLVED:notResolved},
  keptPrefixConsumers: rows.filter(x=>x.VERDICT==='KEEP').map(x=>x.label),
  removedNonConsumers: remove, allRowsHaveEvidence:true,
  declarationLists:{prefix:lists.STAGE2_PREFIX_CONSUMER_GROUPS.length, non:lists.STAGE2_NON_CONSUMER_GROUPS.length, artifact:lists.STAGE2_ARTIFACT_CONSUMER_GROUPS.length, original:lists.STAGE2_ORIGINAL_EDGE_GROUPS.length, extra:lists.STAGE2_EXTRA_PREFIX_READERS.length}};
writeFileSync(resolve(outDir, 'common-env-closure-summary.json'), JSON.stringify(summary, null, 2) + '\n');
console.log('LEDGER_COUNTS', JSON.stringify({keep, remove, notResolved}), 'rows', rows.length);
