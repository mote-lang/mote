import * as fs from 'fs';
const rows = fs.readFileSync(0, 'utf8').split('\n').filter(l => l !== '').map(l => l.split(' '));
const n = Number(rows[0][0]);
const people = rows.slice(1, n + 1).map(([id, name]) => ({ id: Number(id), name, count: 0, total: 0, most: 0 }));
const unknown = new Set<number>();
let sum = 0;
for (const [id, text] of rows.slice(n + 1)) {
  const who = people.find(p => p.id === Number(id)), amount = Number(text);
  if (!who) { unknown.add(Number(id)); continue; }
  who.count++;
  who.total += amount;
  who.most = Math.max(who.most, amount);
  sum += amount;
}
people.sort((a, b) => b.total - a.total || (a.name < b.name ? -1 : a.name > b.name ? 1 : a.id - b.id));
for (const p of people) console.log(`${p.name} ${p.count} ${p.total} ${p.most}`);
for (const u of unknown) console.log(`unknown ${u}`);
console.log(`sum ${sum}`);
