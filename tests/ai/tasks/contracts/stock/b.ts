import * as fs from 'fs';
const changes = fs.readFileSync(0, 'utf8').split('\n').filter(l => l !== '').map(l => l.split(' '));
const items = [...new Set(changes.filter(c => c[0] === 'deliver').map(c => c[1]))].sort();
let refused = changes.filter(c => !items.includes(c[1])).length;
// Each item has a history of its own.
for (const item of items) {
  let here = 0, out = 0;
  for (const [what, name, text] of changes) {
    if (name !== item) continue;
    const n = Number(text);
    if (what === 'deliver') here += n;
    else {
      const from = what === 'sell' ? here : out;
      if (from < n) { refused++; continue; }
      const move = what === 'sell' ? n : -n;
      here -= move;
      out += move;
    }
  }
  console.log(`${item} ${here} ${out}`);
}
console.log(`refused ${refused}`);
