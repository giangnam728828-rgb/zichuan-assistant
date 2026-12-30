import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, resolve, join } from 'node:path';
const [repoP, regP, outP, targetFileListP] = process.argv.slice(2);
const data = JSON.parse(readFileSync(regP, 'utf8'));
const repo = resolve(repoP);
const allTargetRefFiles = new Set(readFileSync(targetFileListP, 'utf8').split('\n').filter(Boolean));
const literalPattern = /targets\/ohos-prefix/;
const importPattern = /(?:import\s+(?:[^'";]*?\s+from\s+)?|require\s*\(\s*|import\s*\(\s*)['"]([^'"]+)['"]/g;
function rel(p) { return p.startsWith(repo + '/') ? p.slice(repo.length + 1) : p; }
function sourcePath(entry) {
  if (!entry || typeof entry !== 'string') return null;
  let p = entry;
  if (p.startsWith('<SRC>/')) p = p.slice(6);
  if (!/^(runtime|tooling|app|packages)\//.test(p)) return null;
  return p;
}
function scanOne(keys, entries) {
  const queue = entries.map(sourcePath).filter(Boolean).map(p => resolve(repo, p));
  const seen = new Set(); const hits = []; const closure = [];
  while (queue.length) {
    const file = queue.shift();
    if (seen.has(file)) continue;
    if (!existsSync(file)) continue;
    seen.add(file);
    let text;
    try { text = readFileSync(file, 'utf8'); } catch { continue; }
    closure.push(rel(file));
    const lines = text.split('\n');
    lines.forEach((line, i) => {
      const keyHit = keys.find(key => line.includes(key));
      if (keyHit || literalPattern.test(line)) hits.push({path: rel(file), line: i + 1, text: line.trim(), via: keyHit || 'targets/ohos-prefix'});
    });
    for (const m of text.matchAll(importPattern)) {
      let spec = m[1];
      if (!spec.startsWith('.') && !spec.startsWith('/')) continue;
      let resolved = spec.startsWith('/') ? resolve(repo, spec.slice(1)) : resolve(dirname(file), spec);
      queue.push(resolved);
    }
  }
  return {closure: closure.sort(), hits};
}
const out = [];
for (const row of data) {
  const keys = [...new Set([...(row.envTargetKeys || []), ...(row.extraTargetKeys || [])])];
  const entries = row.entries || [];
  const scan = scanOne(keys, entries);
  const directTargetFiles = scan.closure.filter(p => allTargetRefFiles.has(p));
  out.push({label: row.label, class: row["class"], mode: row.mode, kind: row.kind, site: row.site,
    entries, argvTarget: row.argvTarget, effectiveTargetKeys: keys, commonTargetKeys: row.commonTargetKeys,
    closureCount: scan.closure.length, closure: scan.closure, targetHits: scan.hits, targetHitFiles: directTargetFiles});
}
writeFileSync(outP, JSON.stringify(out, null, 2) + '\n');
console.log('scanned', out.length, 'withHits', out.filter(x=>x.targetHits.length).length, 'prefixHits', out.filter(x=>x["class"]==='PREFIX_34' && x.targetHits.length).length, 'nonHits', out.filter(x=>x["class"]==='NON_99' && x.targetHits.length).length);
