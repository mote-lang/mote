import * as fs from 'fs';
const text = fs.readFileSync(0, 'utf8');
const end = text.indexOf('\n');
const width = Number(text.slice(0, end));
const blocks = text.slice(end + 1).split(/\n(?: *\n)+/).map(b => b.split(/[ \n]+/).filter(w => w !== '')).filter(b => b.length > 0);
const shown = blocks.map(words => {
  const lines: string[] = [];
  let room = 0; // what is left on the last line
  for (const word of words) {
    if (word.length + 1 <= room) { lines[lines.length - 1] += ' ' + word; room -= word.length + 1; continue; }
    for (let i = 0; i < word.length; i += width) lines.push(word.slice(i, i + width));
    room = width - lines[lines.length - 1].length;
  }
  return lines.join('\n') + '\n';
});
process.stdout.write(shown.join('\n'));
