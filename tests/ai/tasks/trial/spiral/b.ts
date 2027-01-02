import { readFileSync } from "fs";
const t = readFileSync(0, "utf8").split(/\s+/).filter(x => x !== "").map(Number);
const r = t[0], c = t[1];
let top = 0, left = 0, bottom = r - 1, right = c - 1;
const at = (y: number, x: number): number => t[2 + y * c + x];
const out: number[] = [];
while (top <= bottom && left <= right) {
    for (let x = left; x <= right; x++) out.push(at(top, x));
    for (let y = top + 1; y <= bottom; y++) out.push(at(y, right));
    if (top < bottom) for (let x = right - 1; x >= left; x--) out.push(at(bottom, x));
    if (left < right) for (let y = bottom - 1; y > top; y--) out.push(at(y, left));
    top++; left++; bottom--; right--;
}
console.log(out.join(" "));
