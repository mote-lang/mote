import { readFileSync } from "fs";
const lines = readFileSync(0, "utf8").split("\n");
const open = "([{", close = ")]}";
for (let i = 1; i <= Number(lines[0]); i++) {
    let need = "", answer = "";
    const s = lines[i] ?? "";
    for (let p = 0; p < s.length && answer === ""; p++) {
        const o = open.indexOf(s[p]);
        if (o >= 0) need = close[o] + need;
        else if (close.includes(s[p])) {
            if (need[0] === s[p]) need = need.slice(1);
            else answer = "wrong at " + (p + 1);
        }
    }
    console.log(answer !== "" ? answer : need !== "" ? "missing " + need : "ok");
}
