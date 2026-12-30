import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
const p = process.argv[2];
const bytes = readFileSync(p);
console.log(typeof bytes, bytes.length);
console.log(createHash('sha256').update(bytes).digest('hex'));
