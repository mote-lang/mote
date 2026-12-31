// A table in which each different type appears once, so equal types have equal numbers.

import messages;
import lexer;
import syntax;

public struct TypeInfo {
    String kind;                // the name of a built-in type, or `struct` or `enum`
    int decl;                   // of a struct or an enum
    int a;                      // List<a>, Map<a, b>, Option<a>, Result<a>
    int b;
}

public struct Types {
    List<TypeInfo> rows;
    Map<String, int> ids;
    List<int> written;          // what each type in the source is, or 0 if that is not known
    Map<int, boolean> boxed;    // answers already worked out
    Map<int, boolean> memory;
}

public Types makeTypes(int written) {
    mut Types t = Types { rows: [], ids: Map {}, written: [], boxed: Map {}, memory: Map {} };
    for (String kind : split("unknown int long double byte boolean void String", " ")) {
        makeType(mut ref t, kind, -1, 0, 0);
    }
    for (int i = 0; i < written; i++) { add(mut ref t.written, 0); }
    return t;
}

public int makeType(mut ref Types t, String kind, int decl, int a, int b) {
    String key = kind + " " + toString(decl) + " " + toString(a) + " " + toString(b);
    switch (ref t.ids[key]) {
        case Some(id) -> { return id; }
        case None -> { put(mut ref t.ids, key, t.rows.length); }
    }
    add(mut ref t.rows, TypeInfo { kind: kind, decl: decl, a: a, b: b });
    return t.rows.length - 1;
}

public String kindOf(ref Types t, int id) { return copy(ref t.rows[id].kind); }
public boolean isCopied(int id) { return id >= 1 && id <= 5; }
public boolean isNumber(int id) { return id >= 1 && id <= 4; }

public String typeName(ref syntax.Tree p, ref Types t, int id) {
    if (t.rows[id].decl >= 0) {
        int file = messages.fileOf(p.decls[t.rows[id].decl].at);
        if (file > 0) { return p.paths[file] + "." + p.decls[t.rows[id].decl].name; }
        return copy(ref p.decls[t.rows[id].decl].name);
    }
    if (id <= 7) { return copy(ref t.rows[id].kind); }
    mut String name = t.rows[id].kind + "<" + typeName(ref p, ref t, t.rows[id].a);
    if (t.rows[id].b > 0) { name += ", " + typeName(ref p, ref t, t.rows[id].b); }
    return name + ">";
}

// Enums, `Option` and `Result` all look the same through these.

public int caseCount(ref syntax.Tree p, ref Types t, int id) {
    switch (ref t.rows[id].kind) {
        case "Option" -> { return 2; }
        case "Result" -> { return 2; }
        case "enum" -> { return p.decls[t.rows[id].decl].cases.length; }
        default -> { return 0; }
    }
}

public String caseName(ref syntax.Tree p, ref Types t, int id, int which) {
    if (t.rows[id].kind == "Option") {
        if (which == 0) { return "None"; }
        return "Some";
    }
    if (t.rows[id].kind == "Result") {
        if (which == 0) { return "Ok"; }
        return "Fail";
    }
    return copy(ref p.decls[t.rows[id].decl].cases[which].name);
}

// How many values the case carries.
public int caseSize(ref syntax.Tree p, ref Types t, int id, int which) {
    if (t.rows[id].kind == "Option") { return which; }
    if (t.rows[id].kind == "Result") {
        if (which == 0 && t.rows[id].a == 6) { return 0; }
        return 1;
    }
    return p.decls[t.rows[id].decl].cases[which].values.length;
}

public int caseValue(ref syntax.Tree p, ref Types t, int id, int which, int n) {
    if (t.rows[id].kind == "Option") { return t.rows[id].a; }
    if (t.rows[id].kind == "Result") {
        if (which == 1) { return 7; }
        return t.rows[id].a;
    }
    return t.written[p.decls[t.rows[id].decl].cases[which].values[n].type];
}

public int findCase(ref syntax.Tree p, ref Types t, int id, ref String name) {
    for (int i = 0; i < caseCount(ref p, ref t, id); i++) {
        if (caseName(ref p, ref t, id, i) == name) { return i; }
    }
    return -1;
}

// The types whose values are stored directly inside a value of this type.
List<int> inside(ref syntax.Tree p, ref Types t, int id) {
    mut List<int> found = [];
    if (t.rows[id].kind == "struct") {
        for (ref syntax.Param f : p.decls[t.rows[id].decl].params) { add(mut ref found, t.written[f.type]); }
    }
    for (int i = 0; i < caseCount(ref p, ref t, id); i++) {
        for (int n = 0; n < caseSize(ref p, ref t, id, i); n++) {
            add(mut ref found, caseValue(ref p, ref t, id, i, n));
        }
    }
    return found;
}

// An enum that contains itself keeps its values in a block of memory of their own.
public boolean isBoxed(ref syntax.Tree p, mut ref Types t, int id) {
    if (caseCount(ref p, ref t, id) == 0) { return false; }
    switch (ref t.boxed[id]) {
        case Some(known) -> { return known; }
        case None -> { }
    }
    mut Map<int, boolean> seen = Map {};
    mut List<int> list = [id];
    for (int i = 0; i < list.length; i++) {
        for (int inner : inside(ref p, ref t, list[i])) {
            if (!has(ref seen, inner)) {
                put(mut ref seen, inner, true);
                add(mut ref list, inner);
            }
        }
    }
    put(mut ref t.boxed, id, has(ref seen, id));
    return has(ref seen, id);
}

public boolean holdsMemory(ref syntax.Tree p, mut ref Types t, int id) {
    if (id < 7) { return false; }
    String kind = kindOf(ref t, id);
    if (id == 7 || kind == "List" || kind == "Map" || kind == "Result" || isBoxed(ref p, mut ref t, id)) {
        return true;
    }
    switch (ref t.memory[id]) {
        case Some(known) -> { return known; }
        case None -> { }
    }
    mut boolean memory = false;
    for (int inner : inside(ref p, ref t, id)) {
        memory = holdsMemory(ref p, mut ref t, inner) || memory;
    }
    put(mut ref t.memory, id, memory);
    return memory;
}

// The digits of a whole number with its sign, if the expression is one written in the source.
public Option<String> wholeLiteral(ref syntax.Tree p, int e) {
    if (p.exprs[e].kind == "unary" && p.exprs[e].op == "-") {
        int left = p.exprs[e].left;
        if (p.exprs[left].kind == "literal" && p.exprs[left].op == "whole number") {
            return Some("-" + lexer.withoutMarks(ref p.exprs[left].text));
        }
        return None;
    }
    if (p.exprs[e].kind == "literal" && p.exprs[e].op == "whole number") {
        return Some(lexer.withoutMarks(ref p.exprs[e].text));
    }
    return None;
}

public boolean isWholeLiteral(ref syntax.Tree p, int e) {
    switch (wholeLiteral(ref p, e)) {
        case Some(digits) -> { return true; }
        case None -> { return false; }
    }
}

// Does the whole number written as `digits` fit in the number type?
public boolean literalFits(ref String digits, int type) {
    switch (parseLong(ref digits)) {
        case Ok(x) -> {
            if (type == 1) { return x >= -2147483648 && x <= 2147483647; }
            if (type == 4) { return x >= 0 && x <= 255; }
            if (type == 3) { return x >= -9007199254740992 && x <= 9007199254740992; }
            return true;
        }
        case Fail(message) -> { return false; }
    }
}
