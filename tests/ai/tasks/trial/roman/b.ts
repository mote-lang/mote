import { readFileSync } from "fs";
const digits = (one: string, five: string, ten: string): string[] =>
    ["", one, one + one, one + one + one, one + five, five, five + one, five + one + one, five + one + one + one, one + ten];
const places = [["", "M", "MM", "MMM"], digits("C", "D", "M"), digits("X", "L", "C"), digits("I", "V", "X")];
const form = /^(M{0,3})(CM|CD|D?C{0,3})(XC|XL|L?X{0,3})(IX|IV|V?I{0,3})$/;
let sum = 0;
for (const w of readFileSync(0, "utf8").split("\n").filter(x => x.length > 0)) {
    if (/^-?\d+$/.test(w)) {
        const n = Number(w);
        if (n < 1 || n > 3999) { console.log("bad"); continue; }
        sum += n;
        console.log([...String(n).padStart(4, "0")].map((d, i) => places[i][Number(d)]).join(""));
    } else {
        const m = form.exec(w);
        if (!m) { console.log("bad"); continue; }
        const n = places.reduce((s, p, i) => s * 10 + p.indexOf(m[i + 1]), 0);
        sum += n;
        console.log(n);
    }
}
console.log("sum " + sum);
