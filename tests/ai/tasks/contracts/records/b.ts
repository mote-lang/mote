import * as fs from 'fs';
type Person = { name: string, age: number, points: number, text: string };
const [head, ...rest] = fs.readFileSync(0, 'utf8').split('\n').filter(l => l !== '');
function compare(rule: string, a: Person, b: Person): number {
  const field = rule.slice(1) as 'name' | 'age' | 'points';
  const d = a[field] < b[field] ? -1 : a[field] > b[field] ? 1 : 0;
  return rule[0] === '+' ? d : -d;
}
const [one, two] = head.split(' ');
const both = (a: Person, b: Person) => compare(one, a, b) || compare(two, a, b);
const sorted: Person[] = [];
for (const text of rest) {
  const [name, age, points] = text.split(' ');
  const p = { name, age: Number(age), points: Number(points), text };
  let at = sorted.length;
  while (at > 0 && both(sorted[at - 1], p) > 0) at--;
  sorted.splice(at, 0, p);
}
for (const p of sorted) console.log(p.text);
console.log('first: ' + (sorted.filter(p => both(p, sorted[0]) === 0).map(p => p.name).join(' ') || 'none'));
