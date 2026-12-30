import { readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { createHash } from 'node:crypto';
const [repoP, fixedPlanP, outP] = process.argv.slice(2);
const repo = resolve(repoP), plan = JSON.parse(readFileSync(fixedPlanP, 'utf8'));
const rowsByLabel = new Map(plan.rows.map(r => [r.label, r]));
const labels = ['output-utf8','grep-description-jit','grep-description-strict','grep-description-android-old-env','grep-description-linux-old-env','grep-description-openharmony-no-marker'];
const greps = new Set(labels.slice(1));
const defs = labels.map(label => {
  const isGrep = greps.has(label);
  return {
    category: 'ARTIFACT_6_CONSUMER', consumer_group: label, producer_group: 'android-targets',
    secondary_artifact_producer: isGrep ? 'rg-inputs' : '',
    artifact_path: isGrep
      ? '<OUT>/targets/ohos-prefix/node_modules/@deepseek-ai/dsh-tool-fs-search/lib/index.js + <OUT>/grep-description-before/node_modules/@deepseek-ai/dsh-tool-fs-search/lib/index.js'
      : '<OUT>/targets/ohos-prefix/node_modules/@deepseek-ai/dsh-subprocess-local/lib/output.js',
    writer_path_line: isGrep
      ? 'tooling/ohos/run-gates.py:629,708-741; runtime/tests/ohos/current-android-targets.py:144-151,181-187'
      : 'tooling/ohos/run-gates.py:629; runtime/tests/ohos/current-android-targets.py:144-151,181-187',
    reader_path_line: isGrep
      ? 'tooling/ohos/run-gates.py:744-749; runtime/tests/ohos/process-rg-description.test.mjs:20-28,45-46'
      : 'tooling/ohos/run-gates.py:696; runtime/tests/ohos/output-utf8.test.mjs:11-17',
    transport_path: isGrep
      ? 'M6_PROVIDER_PREFIX=prefix(); M6_DESCRIPTION_BEFORE=<OUT>/grep-description-before/.../lib/index.js; M6_DESCRIPTION_AFTER=<OUT>/targets/.../lib/index.js -> test createRequire/import/registered()'
      : 'DSH_OUTPUT_COLLECTOR_TEST_MODULE=<OUT>/targets/.../lib/output.js; DSH_OUTPUT_COLLECTOR_TEST_SHA256 -> test readFile(SHA-256) and import(pathToFileURL)',
    direct_needs_before: 'android-targets;' + (isGrep ? 'rg-inputs' : 'prepared-inputs'),
    direct_needs_base: isGrep ? 'rg-inputs' : 'prepared-inputs',
    added_edge_base_to_before: 'android-targets',
    failure_blocking_basis: 'tooling/ohos/run-gates.py:298-300 (Gates.run) checks every declared need is PASS before command construction; failed or missing producer -> BLOCKED_NOT_RUN before Popen at :319; internal groups use the same guard at :394-396',
    per_item_live_failure_run: 'NOT_RUN_STATIC_BASIS_ONLY (generic contract negatives in run-gates.test.py are RUN and are NOT substituted for these per-item checks)',
    source_evidence_sha256: Object.fromEntries([
      ['tooling/ohos/run-gates.py', createHash('sha256').update(readFileSync(resolve(repoP,'tooling/ohos/run-gates.py'))).digest('hex')],
      [isGrep ? 'runtime/tests/ohos/process-rg-description.test.mjs' : 'runtime/tests/ohos/output-utf8.test.mjs',
       createHash('sha256').update(readFileSync(resolve(repoP, isGrep ? 'runtime/tests/ohos/process-rg-description.test.mjs' : 'runtime/tests/ohos/output-utf8.test.mjs'))).digest('hex')],
      ['runtime/tests/ohos/current-android-targets.py', createHash('sha256').update(readFileSync(resolve(repoP,'runtime/tests/ohos/current-android-targets.py'))).digest('hex')]
    ])
  };
});
const rgRow = {
  category: 'RG_INPUTS_DIRECT', consumer_group: 'rg-inputs', producer_group: 'android-targets',
  secondary_artifact_producer: 'prepared-inputs (existing needs)',
  artifact_path: '<OUT>/targets/ohos-prefix/node_modules/@deepseek-ai/dsh-tool-fs-search/lib/index.js -> <OUT>/grep-description-before/node_modules/@deepseek-ai/dsh-tool-fs-search/lib/index.js',
  writer_path_line: 'tooling/ohos/run-gates.py:629; runtime/tests/ohos/current-android-targets.py:144-151,181-187',
  reader_path_line: 'tooling/ohos/run-gates.py:708-741 (copy2 prefix()/relative at :718; reverse-patch input SHA checks at :727,734)',
  transport_path: 'rg_inputs reads prefix()/relative directly, copies into greps preimage path and unwinds selected patch chain, writing real files consumed by five greps',
  direct_needs_before: 'android-targets;prepared-inputs', direct_needs_base: 'prepared-inputs', added_edge_base_to_before: 'android-targets',
  failure_blocking_basis: 'tooling/ohos/run-gates.py:394-396 (Gates.internal) checks declared android-targets and prepared-inputs PASS before action; missing/failed -> BLOCKED_NOT_RUN',
  per_item_live_failure_run: 'NOT_RUN_STATIC_BASIS_ONLY (generic contract negatives are not substituted)',
  source_evidence_sha256: Object.fromEntries([
    ['tooling/ohos/run-gates.py', createHash('sha256').update(readFileSync(resolve(repoP,'tooling/ohos/run-gates.py'))).digest('hex')],
    ['runtime/tests/ohos/current-android-targets.py', createHash('sha256').update(readFileSync(resolve(repoP,'runtime/tests/ohos/current-android-targets.py'))).digest('hex')]
  ])
};
const out = [...defs, rgRow];
for (const row of out) {
  const r = rowsByLabel.get(row.consumer_group || row.consumer_group);
}
const fields = Object.keys(out[0]);
const cell = v => { const s = typeof v === 'string' ? v : JSON.stringify(v ?? ''); return /[",\n\r]/.test(s) ? '"' + s.replace(/"/g,'""') + '"' : s; };
fsWrite(outP, fields.join(',') + '\n' + out.map(r => fields.map(f => cell(r[f])).join(',')).join('\n') + '\n');
function fsWrite(p,s) { writeFileSync(p,s); }
console.log('artifacts_rows', out.length, 'categories', out.map(r=>r.category).join(','));
