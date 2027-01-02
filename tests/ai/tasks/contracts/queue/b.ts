import * as fs from 'fs';
// The array stays in the order of joining.
const line: { name: string, p: number }[] = [];
const out: string[] = [];
for (const command of fs.readFileSync(0, 'utf8').split('\n').filter(l => l !== '')) {
  const [verb, name, p] = command.split(' ');
  const at = line.findIndex(x => x.name === name);
  if (verb === 'next') {
    if (line.length === 0) { out.push('nobody'); continue; }
    let best = 0;
    line.forEach((x, i) => { if (x.p > line[best].p) best = i; });
    out.push(line.splice(best, 1)[0].name);
  } else if (verb === 'add') {
    if (at >= 0) out.push('refused'); else line.push({ name, p: Number(p) });
  } else if (at < 0) out.push('refused');
  else if (verb === 'change') line[at].p = Number(p);
  else line.splice(at, 1);
}
out.push(`waiting ${line.length}`);
console.log(out.join('\n'));
