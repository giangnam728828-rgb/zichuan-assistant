import fs from 'node:fs';
const p = process.argv[2];
const s = fs.readFileSync(p, 'utf8');
const out = {};
for (const m of s.matchAll(/^(STAGE2_[A-Z0-9_]+)\s*=\s*\[([\s\S]*?)^\]/gm)) {
  const name=m[1]; const body=m[2];
  const vals=[...body.matchAll(/'([^']*)'/g)].map(x=>x[1]);
  out[name]=vals;
}
console.log(JSON.stringify(out, null, 2));
