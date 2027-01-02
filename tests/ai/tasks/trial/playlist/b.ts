import { readFileSync } from "fs";
const lines = readFileSync(0, "utf8").split("\n").filter(l => l !== "");
const list = lines[0].split(" ").map(Number).slice(1);
const back: (() => void)[] = [];
const flip = (p: number, q: number): void => {
    for (let i = p - 1, j = q - 1; i < j; i++, j--) { const t = list[i]; list[i] = list[j]; list[j] = t; }
};
const move = (p: number, q: number): void => { const [x] = list.splice(p - 1, 1); list.splice(q - 1, 0, x); };
for (const line of lines.slice(1)) {
    const w = line.split(" "), p = Number(w[1]), q = Number(w[2]);
    const inside = (x: number): boolean => x >= 1 && x <= list.length;
    let ok = true;
    if (w[0] === "undo") { const f = back.pop(); if (f) f(); else ok = false; }
    else if (w[0] === "insert") {
        if (p >= 1 && p <= list.length + 1) { list.splice(p - 1, 0, q); back.push(() => { list.splice(p - 1, 1); }); } else ok = false;
    } else if (w[0] === "remove") {
        if (inside(p)) { const x = list[p - 1]; list.splice(p - 1, 1); back.push(() => { list.splice(p - 1, 0, x); }); } else ok = false;
    } else if (w[0] === "move") {
        if (inside(p) && inside(q)) { move(p, q); back.push(() => move(q, p)); } else ok = false;
    } else if (inside(p) && inside(q) && p <= q) { flip(p, q); back.push(() => flip(p, q)); } else ok = false;
    console.log(!ok ? "invalid" : list.length === 0 ? "empty" : list.join(" "));
}
