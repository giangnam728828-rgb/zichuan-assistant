import { readFileSync, writeFileSync } from 'node:fs';
const [discoveryP, logP, outJsonP, outCsvP, failCsvP] = process.argv.slice(2);
const discovery = readFileSync(discoveryP, 'utf8').split('\n').filter(Boolean);
const logText = readFileSync(logP, 'utf8');
const lines = logText.split('\n');
const interrupted = new Set();
for (const line of lines) {
  if (line.startsWith('⚠ ')) { const p = line.split(' ')[1]; if (p && p.endsWith('.test.mjs')) interrupted.add(p); }
}
const fileLineIndexes = [];
const info = {};
for (let i = 0; i < lines.length; i++) {
  const line = lines[i];
  const m = line.match(/^([✔✖]) (runtime\/tests\/.*\.test\.mjs)(?: \(([0-9.]+)ms\))?$/);
  if (!m) continue;
  const path = m[2], sym = m[1], ms = m[3] ? Number(m[3]) : null;
  if (!info[path]) info[path] = {path, symbols:new Set(), withMs:[], noMsLines:[], reportLines:[]};
  info[path].symbols.add(sym); info[path].reportLines.push(i+1);
  if (ms === null) info[path].noMsLines.push(i+1);
  else { info[path].withMs.push(ms); fileLineIndexes.push({i,path,ms}); }
}
function errorInBlock(start, end) {
  const block = lines.slice(start, end);
  let firstError = '';
  let code = '';
  for (const b of block) {
    if (!firstError && /^(TypeError|Error|AssertionError|ValueError|KeyError|OSError|Blocked|RangeError|SyntaxError|ERR_|Error \[)/.test(b)) firstError = b.trim();
    const c = b.match(/\bcode:\s*'([^']+)'/);
    if (!code && c) code = c[1];
  }
  if (!firstError) {
    for (const b of block) if (b.includes('Error:') || b.includes('ERR_')) { firstError = b.trim(); break; }
  }
  if (!code) { const c = firstError.match(/ERR_[A-Z0-9_]+/); if (c) code = c[0]; }
  return {firstError, code};
}
const failRows = [];
for (const rec of Object.values(info)) {
  if (rec.withMs.length === 0) continue;
  // Find the first occurrence of a timed file-level summary for this exact path.
  let mi = -1;
  for (let j = 0; j < lines.length; j++) {
    if (lines[j].startsWith('✖ ' + rec.path + ' (')) { mi = j; break; }
    if (lines[j].startsWith('✔ ' + rec.path + ' (')) { mi = j; break; }
  }
  if (mi < 0) continue;
  let start = 0;
  for (let j = mi - 1; j >= 0; j--) {
    if (/^[✔✖] runtime\/tests\/.*\.test\.mjs/.test(lines[j])) { start = j + 1; break; }
  }
  const err = errorInBlock(start, mi);
  failRows.push({path:rec.path, interrupted:interrupted.has(rec.path), duration_ms:Math.max(...rec.withMs), first_error:err.firstError, error_code:err.code, log_line:mi+1});
}
for (const path of interrupted) {
  if (failRows.find(x => x.path === path)) continue;
  let firstError = "", code = "", logLine = "";
  for (let i = 0; i < lines.length; i++) {
    if (!lines[i].startsWith("test at " + path + ":")) continue;
    logLine = i + 1;
    const err = errorInBlock(i, Math.min(lines.length, i + 40));
    firstError = err.firstError; code = err.code; break;
  }
  failRows.push({path, interrupted:true, duration_ms:"", first_error:firstError, error_code:code, log_line:logLine});
}
function triage(path, status, code, first) {
  if (status === "CANCELLED_OR_INTERUPTED_WHILE_RUNNING") return "CANCELLED_DURING_RUNNING_OPERATOR_STOP";
  if (path.includes("/direct/")) return "KNOWN_ENVIRONMENT_PRECONDITION_DIRECT_TESTS";
  if (["ERR_INVALID_ARG_TYPE","ERR_MODULE_NOT_FOUND","ERR_ASSERTION"].includes(code) || first.includes("DSH_TEST_PREFIX") || first.includes("DSH_PREFIX")) return "ENVIRONMENT_PRECONDITION_SUSPECTED_STANDALONE_MODEL_W";
  return "UNRESOLVED_UNKNOWN";
}
for (const fr of failRows) fr.triage_hint = triage(fr.path, fr.interrupted ? "CANCELLED_OR_INTERUPTED_WHILE_RUNNING" : "COMPLETED_FAIL", fr.error_code, fr.first_error);
const errorCounts = {}; for (const fr of failRows) { const k = fr.error_code || "(none)"; errorCounts[k] = (errorCounts[k] || 0) + 1; }
const triageCounts = {}; for (const r of failRows) { triageCounts[r.triage_hint] = (triageCounts[r.triage_hint] || 0) + 1; }
const counts = {};
const rows = [];
for (const path of discovery) {
  const rec = info[path];
  let outcome;
  if (interrupted.has(path)) outcome = 'CANCELLED_OR_INTERUPTED_WHILE_RUNNING';
  else if (!rec) outcome = 'NOT_STARTED_NO_REPORTED';
  else if (rec.withMs.length === 0) outcome = 'NOT_EXECUTED_PENDING_FLUSH_PRINTED_FAIL';
  else if (rec.symbols.has('✔')) outcome = 'COMPLETED_PASS';
  else outcome = 'COMPLETED_FAIL';
  counts[outcome] = (counts[outcome] || 0) + 1;
  const fr = failRows.find(x => x.path === path);
  rows.push({path, outcome, interrupted:interrupted.has(path), duration_ms: fr ? fr.duration_ms : '', first_error: fr ? fr.first_error : '', error_code: fr ? (fr.error_code || '') : '', log_line: fr ? fr.log_line : '', has_ms: rec ? rec.withMs.length > 0 : false, has_no_ms: rec ? rec.noMsLines.length > 0 : false, triage_hint: fr ? fr.triage_hint : ''});
}
const summary = {
  schema:1, status:'NOT_COMPLETED_434_RUN', command:'node --test --test-concurrency=2 <434 discovered runtime/tests/**/*.test.mjs>',
  discovered:discovery.length, raw_node_exit_code:1,
  start_utc:'2026-12-30T09:26:37+0000', end_utc:'2026-12-30T09:40:04+0000',
  operator_cancelled:true,
  cancellation_reason:'Two child test processes (lifecycle-independent-activity.test.mjs and linux-activity.test.mjs) were quiescent with 0 CPU for ~13 minutes at concurrency=2; SIGTERM sent to verified test PIDs; local run stopped after ~13m27s, before Workflow 90-minute timeout.',
  counts,
  total_classified: Object.values(counts).reduce((a,b)=>a+b,0),
  note: 'Unique file-level timed summaries total 92: 85 normal completed failure and 7 interrupted-with-timing; Node also flagged 1 further interrupted file without file-level timing. 261 files got a no-ms pending flush line after termination and are NOT_EXECUTED; 80 files have no file-level line and are NOT_STARTED_NO_REPORTED. No success file. Do not count pending flush failures as executed tests.',
  error_code_counts: errorCounts, triage_counts: triageCounts,
  interrupted_without_file_level_timing: [...interrupted].filter(p => !info[p] || info[p].withMs.length === 0).sort(),
  interrupted_files:[...interrupted].sort(),
  failure_rows:failRows.length
};
writeFileSync(outJsonP, JSON.stringify(summary, null, 2) + '\n');
const fields = Object.keys(rows[0]);
const cell = v => { const s = typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean' ? '' + v : JSON.stringify(v ?? ''); return /[",\n\r]/.test(s) ? '"' + s.replace(/"/g,'""') + '"' : s; };
writeFileSync(outCsvP, fields.join(',') + '\n' + rows.map(r => fields.map(f => cell(r[f])).join(',')).join('\n') + '\n');
const ffields = Object.keys(failRows[0]);
writeFileSync(failCsvP, ffields.join(',') + '\n' + failRows.map(r => ffields.map(f => cell(r[f])).join(',')).join('\n') + '\n');
console.log('class_counts', JSON.stringify(counts), 'sum', summary.total_classified, 'fail_rows', failRows.length);
