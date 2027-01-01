import { readFileSync } from "fs";
const strip = (t: string): string => t.replace(/^ +/, "").replace(/ +$/, "");
const lines = readFileSync(0, "utf8").split("\n");
while (lines.length > 0 && lines[lines.length - 1] === "") lines.pop();
const cells = lines.map(l => l.split("|").map(strip));
const info = cells[0].map((name, i) => {
    const below = cells.slice(1).map(r => r[i] ?? "").filter(c => c !== "");
    const numbers = below.length > 0 && below.every(c => /^-?\d+$/.test(c));
    return { name, numbers, width: Math.max(name.length, ...below.map(c => c.length)), sum: numbers ? below.reduce((a, c) => a + Number(c), 0) : 0 };
});
const show = (r: string[]): string =>
    info.map((c, i) => c.numbers ? (r[i] ?? "").padStart(c.width) : (r[i] ?? "").padEnd(c.width)).join("  ").replace(/ +$/, "");
console.log(show(cells[0]));
console.log(info.map(c => "-".repeat(c.width)).join("  "));
for (const r of cells.slice(1)) console.log(show(r));
for (const c of info) if (c.numbers) console.log(`${c.name}: ${c.sum}`);
