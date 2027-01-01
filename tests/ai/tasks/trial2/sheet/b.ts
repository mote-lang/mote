import { readFileSync } from "fs";
type Ref = { kind: "cell"; c: number; r: number } | { kind: "range"; c: number; r: number; c2: number; r2: number } | { kind: "gone" };
type Node = { kind: "num"; n: number } | Ref | { kind: "fn"; name: string; arg: Ref } | { kind: "neg"; a: Node } | { kind: "par"; a: Node }
    | { kind: "op"; o: string; a: Node; b: Node };
type Content = number | string | { f: Node };
let sheet = new Map<number, Content>();
const key = (c: number, r: number): number => r * 26 + c;
const cellOf = (t: string): number => key(t.charCodeAt(0) - 65, Number(t.slice(1)));
const parse = (t: string): Node => {
    let i = 1;
    const number = (): number => { let n = 0; while (i < t.length && t[i] >= "0" && t[i] <= "9") n = n * 10 + Number(t[i++]); return n; };
    const ref = (): Ref => {
        const c = t.charCodeAt(i++) - 65, r = number();
        if (t[i] !== ":") return { kind: "cell", c, r };
        i++;
        const c2 = t.charCodeAt(i++) - 65;
        return { kind: "range", c, r, c2, r2: number() };
    };
    const one = (): Node => {
        if (t[i] === "-") { i++; return { kind: "neg", a: one() }; }
        if (t[i] === "(") { i++; const a = sum(); i++; return { kind: "par", a }; }
        if (/\d/.test(t[i])) return { kind: "num", n: number() };
        if (/\d/.test(t[i + 1])) return ref();
        const open = t.indexOf("(", i), name = t.slice(i, open);
        i = open + 1;
        const arg = ref();
        i++;
        return { kind: "fn", name, arg };
    };
    const product = (): Node => { let a = one(); while (t[i] === "*" || t[i] === "/") { const o = t[i++]; a = { kind: "op", o, a, b: one() }; } return a; };
    const sum = (): Node => { let a = product(); while (t[i] === "+" || t[i] === "-") { const o = t[i++]; a = { kind: "op", o, a, b: product() }; } return a; };
    return sum();
};
const letter = (c: number): string => String.fromCharCode(65 + c);
const text = (n: Node): string => {
    switch (n.kind) {
        case "num": return String(n.n);
        case "cell": return letter(n.c) + n.r;
        case "range": return `${letter(n.c)}${n.r}:${letter(n.c2)}${n.r2}`;
        case "gone": return "#REF";
        case "fn": return `${n.name}(${text(n.arg)})`;
        case "neg": return "-" + text(n.a);
        case "par": return `(${text(n.a)})`;
        case "op": return text(n.a) + n.o + text(n.b);
    }
};
const each = (n: Node, f: (r: Ref) => Ref): Node => {
    switch (n.kind) {
        case "num": return n;
        case "fn": return { ...n, arg: f(n.arg) };
        case "neg": case "par": return { ...n, a: each(n.a, f) };
        case "op": return { ...n, a: each(n.a, f), b: each(n.b, f) };
        default: return f(n);
    }
};
const rows = (n: number, add: boolean): void => {
    const change = (r: Ref): Ref => {
        if (r.kind === "gone") return r;
        if (add) return r.kind === "cell" ? { ...r, r: r.r + Number(r.r >= n) } : { ...r, r: r.r + Number(r.r >= n), r2: r.r2 + Number(r.r2 >= n) };
        if (r.kind === "cell") return r.r === n ? { kind: "gone" } : { ...r, r: r.r - Number(r.r > n) };
        if (r.r === n && r.r2 === n) return { kind: "gone" };
        return { ...r, r: r.r > n ? r.r - 1 : r.r, r2: r.r2 >= n ? r.r2 - 1 : r.r2 };
    };
    const next = new Map<number, Content>();
    for (const [k, v] of sheet) {
        const r = Math.floor(k / 26), c = k % 26;
        if (!add && r === n) continue;
        next.set(key(c, r < n ? r : add ? r + 1 : r - 1), typeof v === "object" ? { f: each(v.f, change) } : v);
    }
    sheet = next;
};
const members = (r: Ref): number[] => {
    if (r.kind === "gone") return [];
    if (r.kind === "cell") return [key(r.c, r.r)];
    const l: number[] = [];
    for (let y = r.r; y <= r.r2; y++) for (let x = r.c; x <= r.c2; x++) l.push(key(x, y));
    return l;
};
const needs = (k: number): number[] => {
    const v = sheet.get(k), l: number[] = [];
    if (typeof v === "object") each(v.f, r => { for (const m of members(r)) if (typeof sheet.get(m) === "object") l.push(m); return r; });
    return l;
};
const circle = (start: number): boolean => { // does it reach a cycle?
    const state = new Map<number, number>();
    const visit = (k: number): boolean => {
        if (state.get(k) === 1) return true;
        if (state.get(k) === 2) return false;
        state.set(k, 1);
        if (needs(k).some(visit)) return true;
        state.set(k, 2);
        return false;
    };
    return visit(start);
};
class Wrong { constructor(public what: string) {} }
let memo = new Map<number, number | Wrong>();
const valueOf = (k: number): number | string | Wrong | undefined => {
    const v = sheet.get(k);
    if (typeof v !== "object") return v;
    let m = memo.get(k);
    if (m === undefined) { try { m = work(v.f) + 0; } catch (e) { if (!(e instanceof Wrong)) throw e; m = e; } memo.set(k, m); }
    return m;
};
const need = (k: number): number | string | undefined => { const v = valueOf(k); if (v instanceof Wrong) throw v; return v; };
const work = (n: Node): number => {
    switch (n.kind) {
        case "num": return n.n;
        case "gone": throw new Wrong("#REF");
        case "range": throw new Error();
        case "cell": { const v = need(key(n.c, n.r)); if (typeof v === "string") throw new Wrong("#TEXT"); return v ?? 0; }
        case "neg": return 0 - work(n.a);
        case "par": return work(n.a);
        case "fn": {
            if (n.arg.kind === "gone") throw new Wrong("#REF");
            const l = members(n.arg).map(need).filter((v): v is number => typeof v === "number");
            return n.name === "COUNT" ? l.length : n.name === "SUM" ? l.reduce((a, b) => a + b, 0) : l.length ? l.reduce((a, b) => Math.max(a, b)) : 0;
        }
        case "op": {
            const a = work(n.a), b = work(n.b);
            if (n.o === "/" && b === 0) throw new Wrong("#DIV");
            return n.o === "+" ? a + b : n.o === "-" ? a - b : n.o === "*" ? a * b : Math.trunc(a / b);
        }
    }
};
for (const line of readFileSync(0, "utf8").split("\n")) {
    if (line === "") continue;
    const [c, a] = line.split(" ");
    if (c === "set") {
        const t = line.slice(5 + a.length);
        sheet.set(cellOf(a), /^-?\d+$/.test(t) ? Number(t) + 0 : t[0] === "=" ? { f: parse(t.replaceAll(" ", "")) } : t);
    } else if (c === "clear") sheet.delete(cellOf(a));
    else if (c === "insert" || c === "delete") rows(Number(a), c === "insert");
    else {
        const k = cellOf(a), v = sheet.get(k);
        if (c === "show") { console.log(v === undefined ? "" : typeof v === "object" ? "=" + text(v.f) : String(v)); continue; }
        memo = new Map();
        const x = circle(k) ? new Wrong("#CYCLE") : valueOf(k);
        console.log(x === undefined ? "" : x instanceof Wrong ? x.what : String(x));
    }
}
