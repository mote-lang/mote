import { readFileSync } from "fs";
class Item {
    up: Item | null = null;
    text: string | null = null;
    inside = new Map<string, Item>();
    constructor(public name: string) {}
    get folder(): boolean { return this.text === null; }
    add(x: Item): void { this.inside.set(x.name, x); x.up = this; }
    drop(): void { this.up!.inside.delete(this.name); this.up = null; }
    under(x: Item): boolean { for (let n: Item | null = this; n; n = n.up) if (n === x) return true; return false; }
    path(): string { return this.up ? (this.up.up ? this.up.path() : "") + "/" + this.name : "/"; }
    copy(): Item { const c = new Item(this.name); c.text = this.text; for (const x of this.inside.values()) c.add(x.copy()); return c; }
    size(): number { let n = this.text?.length ?? 0; for (const x of this.inside.values()) n += x.size(); return n; }
}
const root = new Item("");
let here = root;
const back: { run: () => void; gone: Item | null }[] = [];
const fail = (): never => { throw "error"; };
// Where a path leads: what is there, or the folder and the name of something new.
const look = (p: string): { item: Item | null; parent: Item; name: string } => {
    let at: Item | null = p[0] === "/" ? root : here, parent = at, name = "";
    for (const x of p.split("/").filter(x => x !== "")) {
        if (!at || !at.folder) return fail();
        if (x === ".") continue;
        if (x === "..") { at = at.up ?? at; continue; }
        parent = at; name = x; at = at.inside.get(x) ?? null;
    }
    return { item: at, parent, name };
};
const have = (p: string): Item => look(p).item ?? fail();
const order = (a: string, b: string): number => a < b ? -1 : a > b ? 1 : 0;
const run = (line: string): string | null => {
    const [c, a, b] = line.split(" ");
    switch (c) {
        case "mkdir": {
            const w = look(a);
            if (w.item) fail();
            const x = new Item(w.name);
            w.parent.add(x); back.push({ run: () => x.drop(), gone: x });
            return null;
        }
        case "write": {
            const w = look(a), t = line.slice(c.length + a.length + 2);
            if (w.item) {
                const x = w.item;
                if (x.folder) fail();
                const before = x.text; x.text = t; back.push({ run: () => { x.text = before; }, gone: null });
            } else { const x = new Item(w.name); x.text = t; w.parent.add(x); back.push({ run: () => x.drop(), gone: x }); }
            return null;
        }
        case "rm": {
            const x = have(a);
            if (here.under(x)) fail();
            const up = x.up!;
            x.drop(); back.push({ run: () => up.add(x), gone: null });
            return null;
        }
        case "mv": case "cp": {
            const x = have(a);
            if (x === root) fail();
            const w = look(b);
            const into = w.item?.folder ? w.item : w.item ? fail() : w.parent;
            const name = w.item ? x.name : w.name;
            if (into.inside.has(name)) fail();
            if (c === "cp") {
                const y = x.copy(); y.name = name; into.add(y); back.push({ run: () => y.drop(), gone: y });
                return null;
            }
            if (here.under(x) || into.under(x)) fail();
            const from = x.up!, was = x.name;
            x.drop(); x.name = name; into.add(x);
            back.push({ run: () => { x.drop(); x.name = was; from.add(x); }, gone: x });
            return null;
        }
        case "undo": {
            const u = back[back.length - 1];
            if (!u) return fail();
            if (u.gone && here.under(u.gone)) fail();
            back.pop(); u.run();
            return null;
        }
        case "cd": { const x = have(a); if (!x.folder) fail(); here = x; return null; }
        case "pwd": return here.path();
        case "cat": return have(a).text ?? fail();
        case "size": return String(have(a).size());
        case "ls": {
            const x = have(a);
            if (!x.folder) return x.name;
            return [...x.inside.keys()].sort(order).map(n => x.inside.get(n)!.folder ? n + "/" : n).join("\n") || "(empty)";
        }
        default: {
            const l: string[] = [];
            const all = (x: Item): void => { for (const y of x.inside.values()) { if (y.name === a) l.push(y.path()); all(y); } };
            all(root);
            return l.sort(order).join("\n") || "(none)";
        }
    }
};
const out: string[] = [];
for (const line of readFileSync(0, "utf8").split("\n")) {
    if (line === "") continue;
    try { const r = run(line); if (r !== null) out.push(r); } catch (e) { if (e !== "error") throw e; out.push("error"); }
}
process.stdout.write(out.map(x => x + "\n").join(""));
