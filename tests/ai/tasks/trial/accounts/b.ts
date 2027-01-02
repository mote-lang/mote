import { readFileSync } from "fs";
const m = new Map<string, number>();
const run = (c: string, a: string, b: string, d: string): boolean => {
    const x = m.get(a), y = m.get(b);
    switch (c) {
        case "open": if (x !== undefined) return false; m.set(a, Number(b)); return true;
        case "deposit": if (x === undefined) return false; m.set(a, x + Number(b)); return true;
        case "transfer":
            if (x === undefined || y === undefined || x < Number(d)) return false;
            if (a !== b) { m.set(a, x - Number(d)); m.set(b, y + Number(d)); }
            return true;
        default:
            if (x === undefined || y === undefined || a === b) return false;
            m.delete(a); m.set(b, x + y); return true;
    }
};
readFileSync(0, "utf8").split("\n").filter(l => l !== "").forEach((l, i) => {
    const [c, a, b, d] = l.split(" ");
    if (!run(c, a, b, d)) console.log(`line ${i + 1} refused`);
});
let total = 0;
for (const k of [...m.keys()].sort()) { console.log(`${k} ${m.get(k)}`); total += m.get(k)!; }
console.log("total " + total);
