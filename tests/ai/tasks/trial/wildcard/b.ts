import { readFileSync } from "fs";
let m = 0;
for (const line of readFileSync(0, "utf8").split("\n")) {
    if (line === "") continue;
    const [p, t] = line.split(" ");
    let i = 0, j = 0, star = -1, from = 0;
    while (j < t.length) {
        if (i < p.length && p[i] === "*") { star = i++; from = j; }
        else if (i < p.length && (p[i] === "?" || p[i] === t[j])) { i++; j++; }
        else if (star >= 0) { i = star + 1; j = ++from; }
        else break;
    }
    while (j === t.length && p[i] === "*") i++;
    const yes = j === t.length && i === p.length;
    if (yes) m++;
    console.log(yes ? "yes" : "no");
}
console.log("matches " + m);
