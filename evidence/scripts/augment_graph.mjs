import { readFileSync, writeFileSync } from 'node:fs';
const [graphP, outP] = process.argv.slice(2);
const g = JSON.parse(readFileSync(graphP, 'utf8'));
const ids = {
  base: {commit:'f567728ac489115953ed7f110d2c3c39caaea68f', tree:'61890f8a25789af7945d33fb63429a642f7f6590', workingChanges:[]},
  before: {commit:'5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22', tree:'4eb8e88d7d0506f349211f6cd85cf21d2383322d', workingChanges:[]},
  fixed: {commit:'5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22', tree:'4eb8e88d7d0506f349211f6cd85cf21d2383322d', workingChanges:['tooling/ohos/run-gates.py','tooling/ohos/tests/run-gates.test.py']}
};
for (const k of Object.keys(ids)) {
  g.summary[k].commit = ids[k].commit;
  g.summary[k].commitTree = ids[k].tree;
  g.summary[k].workingChanges = ids[k].workingChanges;
}
g.identities = ids;
writeFileSync(outP, JSON.stringify(g, null, 2) + '\n');
console.log('augmented');
