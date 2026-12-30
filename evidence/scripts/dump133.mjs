import fs from 'node:fs';
const [baseP, beforeP, fixedP, listsP, csv133P, outP] = process.argv.slice(2);
const load = p => JSON.parse(fs.readFileSync(p, 'utf8'));
const base = load(baseP), before = load(beforeP), fixed = load(fixedP), lists = load(listsP);
const csv = fs.readFileSync(csv133P, 'utf8');
const labels = csv.split('\n').slice(1).map(l => l.split(',')[0].replace(/^\uFEFF/, '')).filter(Boolean);
const prefix = new Set(lists.STAGE2_PREFIX_CONSUMER_GROUPS);
const non = new Set(lists.STAGE2_NON_CONSUMER_GROUPS);
const extra = new Set(lists.STAGE2_EXTRA_PREFIX_READERS);
const artifact = new Set(lists.STAGE2_ARTIFACT_CONSUMER_GROUPS);
const maps = {base: new Map(base.rows.map(r => [r.label,r])), before: new Map(before.rows.map(r => [r.label,r])), fixed: new Map(fixed.rows.map(r => [r.label,r]))};
const isTarget = v => typeof v === 'string' && v.includes('targets/ohos-prefix');
const out = [];
for (const label of labels) {
  const r = maps.fixed.get(label);
  const commonTarget = Object.entries(r.common || {}).filter(([k,v]) => isTarget(v));
  const envTarget = Object.entries(r.env || {}).filter(([k,v]) => isTarget(v));
  const extraTarget = Object.entries(r.extra || {}).filter(([k,v]) => isTarget(v));
  const argvTarget = (r.argv || []).filter(v => isTarget(v));
  const srcEntries = [];
  const addEntry = p => {
    if (typeof p !== 'string') return;
    let x = p;
    if (x.startsWith('<SRC>/')) x = x.slice(6);
    if (x.startsWith('runtime/') || x.startsWith('tooling/') || x.startsWith('app/') || x.startsWith('packages/')) srcEntries.push(x);
  };
  for (const t of (r.explicitTests || [])) addEntry(t);
  for (const t of (r.imports || [])) addEntry(t);
  for (const a of (r.argv || [])) if (typeof a === 'string' && /\.(mjs|js|py|sh|ts|c|dart|ets)$/.test(a)) addEntry(a);
  out.push({label, class: prefix.has(label) ? 'PREFIX_34' : (non.has(label) ? 'NON_99' : (artifact.has(label) ? 'ARTIFACT_6' : (extra.has(label) ? 'EXTRA_20' : 'OTHER'))),
    mode: r.mode || '', kind: r["kind"], site: r.site, tests: r.explicitTests || [], imports: r.imports || [], entries: [...new Set(srcEntries)],
    helper: r.helper || '', argvTarget, commonTargetKeys: commonTarget.map(x=>x[0]), envTargetKeys: envTarget.map(x=>x[0]), extraTargetKeys: extraTarget.map(x=>x[0]),
    commonKeys: Object.keys(r.common || {}), envKeys: Object.keys(r.env || {}), extraKeys: Object.keys(r.extra || {}),
    baseNeeds: maps.base.get(label).needs, beforeNeeds: maps.before.get(label).needs, fixedNeeds: r.needs,
    argv: r.argv || [], env: r.env || {}, common: r.common || {}, extra: r.extra || {} });
}
fs.writeFileSync(outP, JSON.stringify(out, null, 2) + '\n');
console.log('labels', out.length, 'prefix', out.filter(x=>x.class==='PREFIX_34').length, 'non', out.filter(x=>x.class==='NON_99').length);
