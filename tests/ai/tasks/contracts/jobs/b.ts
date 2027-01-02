import * as fs from 'fs';
const [first, ...rules] = fs.readFileSync(0, 'utf8').split('\n').filter(l => l !== '').map(l => l.split(' '));
let left = first.slice().sort();
const order: string[] = [];
for (;;) {
  const next = left.find(n => !rules.some(([a, b]) => b === n && left.includes(a)));
  if (next === undefined) break;
  order.push(next);
  left = left.filter(n => n !== next);
}
console.log(['order:', ...order].join(' '));
if (left.length) console.log(['never:', ...left].join(' '));
