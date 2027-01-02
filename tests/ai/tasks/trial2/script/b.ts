import { readFileSync } from "fs";
type V = number | boolean | string | V[];
type Scope = { vars: Map<string, V>; up: Scope | null };
type E = (s: Scope) => V;
class Stop extends Error { constructor(public kind: string) { super(kind); } }
const src = readFileSync(0, "utf8");
const words: string[] = [];
for (let i = 0; i < src.length;) {
    const c = src[i];
    if (c === " " || c === "\n" || c === "\t" || c === "\r") { i++; continue; }
    if (c === "#") { while (i < src.length && src[i] !== "\n") i++; continue; }
    let j = i + 1;
    if (c === '"') { while (src[j] !== '"') j++; j++; }
    else if (/[a-z]/.test(c)) while (j < src.length && /[a-z]/.test(src[j])) j++;
    else if (/\d/.test(c)) while (j < src.length && /\d/.test(src[j])) j++;
    else if (["||", "&&", "==", "!=", "<=", ">="].includes(src.slice(i, i + 2))) j++;
    words.push(src.slice(i, j)); i = j;
}
let p = 0;
const out: string[] = [];
const globals: Scope = { vars: new Map(), up: null };
const fns = new Map<string, { names: string[]; body: S[] }>();
type S = (s: Scope) => { value: V } | null;
const skip = (w: string): void => { if (words[p++] !== w) throw new Error("expected " + w + " at " + p); };
const isOne = (w: string): boolean => { if (words[p] === w) { p++; return true; } return false; };
const bool = (v: V): boolean => { if (typeof v !== "boolean") throw new Stop("type"); return v; };
const int = (v: V): number => { if (typeof v !== "number") throw new Stop("type"); return v; };
const arr = (v: V): V[] => { if (!Array.isArray(v)) throw new Stop("type"); return v; };
const print = (v: V): string => Array.isArray(v) ? "[" + v.map(x => typeof x === "string" ? `"${x}"` : print(x)).join(", ") + "]" : String(v);
const holder = (s: Scope, n: string): Map<string, V> => {
    for (let q: Scope | null = s; q; q = q.up) if (q.vars.has(n)) return q.vars;
    throw new Stop("name");
};
const check = (n: number, length: number): number => { if (n < 0 || n >= length) throw new Stop("index"); return n; };
const power: Record<string, number> = { "||": 1, "&&": 2, "==": 3, "!=": 3, "<": 4, "<=": 4, ">": 4, ">=": 4, "+": 5, "-": 5, "*": 6, "/": 6, "%": 6 };
const order = (o: string, a: V, b: V): boolean => {
    if (!(typeof a === "number" && typeof b === "number") && !(typeof a === "string" && typeof b === "string")) throw new Stop("type");
    return o === "<" ? a < b : o === "<=" ? a <= b : o === ">" ? a > b : a >= b;
};
const two = (o: string, l: E, r: E): E => {
    if (o === "||") return s => bool(l(s)) || bool(r(s));
    if (o === "&&") return s => bool(l(s)) && bool(r(s));
    return s => {
        const a = l(s), b = r(s);
        if (o === "==") return a === b;
        if (o === "!=") return a !== b;
        if (o[0] === "<" || o[0] === ">") return order(o, a, b);
        if (o === "+" && typeof a === "string" && typeof b === "string") return a + b;
        const x = int(a), y = int(b);
        if (o === "+") return x + y;
        if (o === "-") return x - y;
        if (o === "*") return x * y + 0;
        if (y === 0) throw new Stop("zero");
        return (o === "/" ? Math.trunc(x / y) : x % y) + 0;
    };
};
const expression = (least: number): E => {
    let left = prefix();
    for (;;) {
        const o = words[p], w = power[o] ?? 0;
        if (w < least || w === 0) return left;
        p++;
        left = two(o, left, expression(w + 1));
    }
};
const prefix = (): E => {
    if (isOne("!")) { const e = prefix(); return s => !bool(e(s)); }
    if (isOne("-")) { const e = prefix(); return s => 0 - int(e(s)); }
    let e = primary();
    while (isOne("[")) {
        const a = e, i = expression(1);
        skip("]");
        e = s => {
            const x = a(s), n = i(s);
            if (typeof x !== "string" && !Array.isArray(x)) throw new Stop("type");
            return x[check(int(n), x.length)];
        };
        target = { a, i };
    }
    return e;
};
let target: { a: E; i: E } | null = null;
const several = (close: string): E[] => {
    const r: E[] = [];
    while (!isOne(close)) { r.push(expression(1)); isOne(","); }
    return r;
};
const primary = (): E => {
    const w = words[p++];
    if (w === "(") { const e = expression(1); skip(")"); return e; }
    if (w === "[") { const l = several("]"); return s => l.map(e => e(s)); }
    if (w[0] === '"') { const t = w.slice(1, -1); return () => t; }
    if (/^\d/.test(w)) { const n = Number(w); return () => n; }
    if (w === "true" || w === "false") return () => w === "true";
    if (!isOne("(")) return s => holder(s, w).get(w)!;
    const l = several(")");
    const fixed: Record<string, [number, (v: V[]) => V]> = {
        len: [1, v => { if (typeof v[0] !== "string" && !Array.isArray(v[0])) throw new Stop("type"); return v[0].length; }],
        push: [2, v => arr(v[0]).push(v[1])],
        pop: [1, v => { const a = arr(v[0]); if (a.length === 0) throw new Stop("index"); return a.pop()!; }],
        str: [1, v => print(v[0])],
    };
    return s => {
        const b = Object.hasOwn(fixed, w) ? fixed[w] : undefined, f = fns.get(w);
        if (!b && !f) throw new Stop("name");
        if (l.length !== (b ? b[0] : f!.names.length)) throw new Stop("arguments");
        const v = l.map(e => e(s));
        if (b) return b[1](v);
        const inner: Scope = { vars: new Map(f!.names.map((n, i) => [n, v[i]])), up: globals };
        return perform(f!.body, inner)?.value ?? 0;
    };
};
const perform = (body: S[], s: Scope): { value: V } | null => {
    for (const x of body) { const r = x(s); if (r) return r; }
    return null;
};
const block = (): S[] => { skip("{"); const r: S[] = []; while (!isOne("}")) r.push(statement()); return r; };
const inside = (body: S[], s: Scope): { value: V } | null => perform(body, { vars: new Map(), up: s });
const end = <T>(x: T): T => { skip(";"); return x; };
const statement = (): S => {
    if (isOne("let")) { const n = words[p++]; skip("="); const e = end(expression(1)); return s => { s.vars.set(n, e(s)); return null; }; }
    if (isOne("print")) { const e = end(expression(1)); return s => { out.push(print(e(s))); return null; }; }
    if (isOne("return")) { const e = end(expression(1)); return s => ({ value: e(s) }); }
    if (isOne("if")) {
        const e = expression(1), a = block(), b = isOne("else") ? block() : [];
        return s => inside(bool(e(s)) ? a : b, s);
    }
    if (isOne("while")) {
        const e = expression(1), b = block();
        return s => { while (bool(e(s))) { const r = inside(b, s); if (r) return r; } return null; };
    }
    const first = words[p];
    if (words[p + 1] === "=") { p += 2; const e = end(expression(1)); return s => { const v = e(s); holder(s, first).set(first, v); return null; }; }
    const e = expression(1);
    if (isOne("=")) {
        const { a, i } = target!;
        const v = end(expression(1));
        return s => {
            const x = a(s), n = i(s), y = v(s), list = arr(x);
            list[check(int(n), list.length)] = y;
            return null;
        };
    }
    return end((s: Scope) => { e(s); return null; });
};
const main: S[] = [];
while (p < words.length) {
    if (isOne("fn")) {
        const n = words[p++], names: string[] = [];
        skip("(");
        while (!isOne(")")) { names.push(words[p++]); isOne(","); }
        fns.set(n, { names, body: block() });
    } else main.push(statement());
}
try { perform(main, globals); } catch (e) { if (!(e instanceof Stop)) throw e; out.push("error: " + e.kind); }
process.stdout.write(out.map(x => x + "\n").join(""));
