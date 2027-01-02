import * as fs from 'fs';
const cells = fs.readFileSync(0, 'utf8').split('\n').slice(0, 9).join('').split('').map(c => c === '.' ? 0 : Number(c));
const peers: number[][] = [];
for (let i = 0; i < 81; i++) {
  const own: number[] = [];
  for (let j = 0; j < 81; j++) {
    const row = Math.floor(i / 9) === Math.floor(j / 9), col = i % 9 === j % 9;
    const box = Math.floor(i / 27) === Math.floor(j / 27) && Math.floor(i % 9 / 3) === Math.floor(j % 9 / 3);
    if (i !== j && (row || col || box)) own.push(j);
  }
  peers.push(own);
}
function fill(now: number[]): number[] | null {
  let at = -1, fewest: number[] = [];
  for (let i = 0; i < 81; i++) {
    if (now[i] !== 0) continue;
    const used = new Set(peers[i].map(p => now[p]));
    const can = [1, 2, 3, 4, 5, 6, 7, 8, 9].filter(d => !used.has(d));
    if (at < 0 || can.length < fewest.length) { at = i; fewest = can; }
  }
  if (at < 0) return now;
  for (const d of fewest) {
    const next = now.slice();
    next[at] = d;
    const done = fill(next);
    if (done) return done;
  }
  return null;
}
const clash = cells.some((c, i) => c !== 0 && peers[i].some(p => cells[p] === c));
const answer = clash ? null : fill(cells);
if (!answer) console.log('none');
else for (let y = 0; y < 9; y++) console.log(answer.slice(y * 9, y * 9 + 9).join(''));
