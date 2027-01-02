import * as fs from 'fs';
const [a, b] = fs.readFileSync(0, 'utf8').split('\n').slice(0, 2).map(l => l.trim().split(' ').slice(1).map(Number));
// For each length, the earliest end in b is not enough here, so all starts are remembered by a pair of positions.
const memo = new Map<number, number>();
function longest(i: number, j: number): number {
  if (i >= a.length || j >= b.length) return 0;
  const key = i * 1000 + j;
  const known = memo.get(key);
  if (known !== undefined) return known;
  const at = b.indexOf(a[i], j);
  const value = Math.max(longest(i + 1, j), at < 0 ? 0 : 1 + longest(i + 1, at + 1));
  memo.set(key, value);
  return value;
}
const parts: number[] = [];
let i = 0, j = 0, left = longest(0, 0);
while (left > 0) {
  for (let p = i; ; p++) {
    const at = b.indexOf(a[p], j);
    if (at >= 0 && 1 + longest(p + 1, at + 1) === left) { parts.push(a[p]); i = p + 1; j = at + 1; left--; break; }
  }
}
console.log(parts.length);
console.log(parts.length ? parts.join(' ') : 'empty');
