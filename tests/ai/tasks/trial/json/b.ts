import { readFileSync } from "fs";
const s = readFileSync(0, "utf8");
let i = 0;
const space = (): void => { while (s[i] === " " || s[i] === "\n") i++; };
const bad = (): never => { throw new Error("bad"); };
const text = (): string => {
    if (s[i] !== '"') bad();
    const start = i++;
    while (i < s.length && s[i] !== '"') { if (s[i] < " " || s[i] > "~" || s[i] === "\\") bad(); i++; }
    if (i >= s.length) bad();
    return s.slice(start, ++i);
};
const many = (close: string, tab: string, item: () => string): string => {
    const open = s[i++];
    space();
    if (s[i] === close) { i++; return open + close; }
    const parts: string[] = [];
    for (;;) {
        space(); parts.push(tab + "  " + item()); space();
        const c = s[i++];
        if (c === close) return open + "\n" + parts.join(",\n") + "\n" + tab + close;
        if (c !== ",") bad();
    }
};
const value = (tab: string): string => {
    space();
    const c = s[i];
    if (c === "[") return many("]", tab, () => value(tab + "  "));
    if (c === "{") return many("}", tab, () => {
        const k = text(); space();
        if (s[i++] !== ":") bad();
        return k + ": " + value(tab + "  ");
    });
    if (c === '"') return text();
    const start = i;
    while (i < s.length && /[-a-zA-Z0-9.+]/.test(s[i])) i++;
    const w = s.slice(start, i);
    return /^(true|false|null|0|-?[1-9]\d{0,14})$/.test(w) ? w : bad();
};
try {
    const v = value(""); space();
    if (i < s.length) bad();
    console.log(v);
} catch { console.log("invalid"); }
