import * as fs from 'fs';
const rows = fs.readFileSync(0, 'utf8').trim().split('\n').map(l => l.split(' ').map(Number));
const limit = rows[0][0];
// Keeps the best value for each total weight that can be reached.
let reached = new Map<number, number>([[0, 0]]);
for (const [weight, value] of rows.slice(1)) {
  const next = new Map(reached);
  for (const [w, v] of reached) {
    if (w + weight <= limit && (next.get(w + weight) ?? -1) < v + value) next.set(w + weight, v + value);
  }
  reached = next;
}
console.log(Math.max(...reached.values()));
