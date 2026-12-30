import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, resolve, join } from 'node:path';
const [repoP, regP, outP, indexP] = process.argv.slice(2);
const data = JSON.parse(readFileSync(regP, 'utf8'));
const repo = resolve(repoP);
const indexList = readFileSync(indexP, 'utf8').split('\n').filter(Boolean);
const byName = {};
for (const p of indexList) { const b = p.split('/').at(-1); (byName[b] ||= []).push(p); }
const literalPattern = /targets\/ohos-prefix/;
const importPattern = /(?:import\s+(?:[^'";]*?\s+from\s+)?|require\s*\(\s*|import\s*\(\s*)['"]([^'"]+)['"]/g;
const stringPattern = /['"]([^'\n\r"]+)['"]/g;
const extPattern = /\.(mjs|py|sh|js|c|ts)$/;
function rel(p) { return p.startsWith(repo + '/') ? p.slice(repo.length + 1) : p; }
function sourcePath(entry) {
  if (!entry || typeof entry !== 'string') return null;
  let p = entry;
  if (p.startsWith('<SRC>/')) p = p.slice(6);
  if (!/^(runtime|tooling|app|packages)\//.test(p)) return null;
  return p;
}
function addString(queue, spec, file) {
  if (!spec || spec.length < 4 || spec.length > 300) return;
  if (/[\s$`{}]/.test(spec) || spec.startsWith('node:') || spec.startsWith('http:') || spec.startsWith('day:')) return;
  let s = spec.startsWith('<SRC>/') ? spec.slice(6) : spec;
  if (s.startsWith('/')) return;
  if (extPattern.test(s)) {
    const local = resolve(dirname(file), s);
    if (existsSync(local)) { queue.push(local); return; }
    const root = resolve(repo, s);
    if (existsSync(root)) { queue.push(root); return; }
    const base = s.split('/').at(-1);
    const hits = byName[base] || [];
    for (const h of hits) queue.push(resolve(repo, h));
  }
}
function scanOne(keys, entries) {
  const queue = entries.map(sourcePath).filter(Boolean).map(p => resolve(repo, p));
  const seen = new Set(); const hits = []; const closure = []; const missing = [];
  while (queue.length) {
    const file = queue.shift();
    if (seen.has(file)) continue;
    if (!existsSync(file)) { missing.push(rel(file)); continue; }
    seen.add(file);
    let text;
    try { text = readFileSync(file, 'utf8'); } catch { continue; }
    closure.push(rel(file));
    const lines = text.split('\n');
    lines.forEach((line, i) => {
      const keyHit = keys.find(key => line.includes(key));
      if (keyHit || literalPattern.test(line)) hits.push({path: rel(file), line: i + 1, text: line.trim(), via: keyHit || 'targets/ohos-prefix'});
    });
    for (const m of text.matchAll(importPattern)) addString(queue, m[1], file);
    for (const m of text.matchAll(stringPattern)) addString(queue, m[1], file);
  }
  return {closure: closure.sort(), hits, missing: [...new Set(missing)].sort()};
}
const out = [];
for (const row of data) {
  const keys = [...new Set([...(row.envTargetKeys || []), ...(row.extraTargetKeys || [])])];
  const scan = scanOne(keys, row.entries || []);
  out.push({label: row.label, "class": row["class"], mode: row.mode, kind: row.kind, site: row.site,
    entries: row.entries || [], argvTarget: row.argvTarget, effectiveTargetKeys: keys,
    closureCount: scan.closure.length, closure: scan.closure, missing: scan.missing, targetHits: scan.hits});
}
writeFileSync(outP, JSON.stringify(out, null, 2) + '\n');
console.log('scanned', out.length, 'withHits', out.filter(x=>x.targetHits.length).length, 'prefixHits', out.filter(x=>x["class"]==='PREFIX_34' && x.targetHits.length).length, 'nonHits', out.filter(x=>x["class"]==='NON_99' && x.targetHits.length).length, 'maxClosure', Math.max(...out.map(x=>x.closureCount)));
