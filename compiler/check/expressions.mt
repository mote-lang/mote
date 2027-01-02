// Checks expressions, and finds the type of each.

import messages;
import lexer;
import syntax;
import parser;
import typing;
import check/checker;

public int checkValue(ref syntax.Tree p, mut ref checker.Checker c, int e, int want) {
    checkExpr(ref p, mut ref c, e, want, true);
    checker.fit(ref p, mut ref c, e, want);
    return checker.valueType(ref c, e);
}

// Looks at a value without taking it, as operators do.
public int look(ref syntax.Tree p, mut ref checker.Checker c, int e, int want) {
    checkExpr(ref p, mut ref c, e, want, false);
    checker.fit(ref p, mut ref c, e, want);
    return checker.valueType(ref c, e);
}

int setType(mut ref checker.Checker c, int e, int type) {
    c.expr_type[e] = type;
    return type;
}

public boolean isStored(ref syntax.Tree p, int e) {
    return p.exprs[e].kind == "name" || p.exprs[e].kind == "field" || p.exprs[e].kind == "index";
}

List<String> fieldNames(ref syntax.Tree p, int decl) {
    mut List<String> names = [];
    for (ref syntax.Param f : p.decls[decl].params) { add(mut ref names, copy(ref f.name)); }
    return names;
}

public void suggestCase(ref syntax.Tree p, mut ref checker.Checker c, long at, int type, ref String name) {
    mut List<String> names = [];
    for (int i = 0; i < typing.caseCount(ref p, ref c.types, type); i++) {
        add(mut ref names, typing.caseName(ref p, ref c.types, type, i));
    }
    messages.suggest(mut ref c.errors, at, ref name, ref names);
}

// Finds the type of a place, without using it yet. `in_switch` allows `map[key]`.
public int checkPlace(ref syntax.Tree p, mut ref checker.Checker c, int e, boolean in_switch) {
    long at = p.exprs[e].at;
    int left = p.exprs[e].left;
    if (p.exprs[e].kind == "name") {
        if (p.exprs[e].prefix != "" || has(ref c.function_params, ref p.exprs[e].text)) {
            messages.report(mut ref c.errors, at, "function-as-value", "A function is not a value.",
                            "Call it, or give its name to a function that takes one.", ref p.exprs[e].text);
            return 0;
        }
        int v = checker.findVar(ref c, ref p.exprs[e].text);
        if (v < 0) {
            messages.report(mut ref c.errors, at, "unknown-name", "There is no variable with this name here.",
                            "Declare it first, or check the spelling.", ref p.exprs[e].text);
            mut List<String> names = [];
            for (ref checker.Var other : c.vars) { add(mut ref names, copy(ref other.name)); }
            messages.suggest(mut ref c.errors, at, ref p.exprs[e].text, ref names);
            return 0;
        }
        c.vars[v].used = true;
        return setType(mut ref c, e, c.vars[v].type);
    }
    mut int base = 0;
    if (isStored(ref p, left)) {
        base = checkPlace(ref p, mut ref c, left, false);
    } else {
        base = checkExpr(ref p, mut ref c, left, 0, false);
    }
    String kind = typing.kindOf(ref c.types, base);
    if (p.exprs[e].kind == "field") {
        if (base == 0) { return 0; }
        if (kind == "struct") {
            for (ref syntax.Param f : p.decls[c.types.rows[base].decl].params) {
                if (f.name == p.exprs[e].text) { return setType(mut ref c, e, c.types.written[f.type]); }
            }
        }
        if (p.exprs[e].text == "$length" && base == 7) { return setType(mut ref c, e, 1); }
        if (p.exprs[e].text == "length") {
            if (kind == "List" || kind == "Map") { return setType(mut ref c, e, 1); }
            if (base == 7) {
                messages.report(mut ref c.errors, at, "habit-length", "A `String` has no `length`.",
                                "Write `countBytes(ref text)` or `countChars(ref text)`.", "");
                return 0;
            }
        }
        messages.reportTypes(mut ref c.errors, at, "unknown-field", "This value has no field with this name.", "", "",
                             typing.typeName(ref p, ref c.types, base));
        if (kind == "struct") {
            List<String> names = fieldNames(ref p, c.types.rows[base].decl);
            messages.suggest(mut ref c.errors, at, ref p.exprs[e].text, ref names);
        }
        return 0;
    }
    // Working out the position must not change the list that it belongs to.
    int loans = c.loans.length;
    int right = p.exprs[e].right;
    checker.lend(ref p, mut ref c, left, "read", 0);
    if (kind == "Map") {
        look(ref p, mut ref c, right, c.types.rows[base].a);
        checker.endLoans(mut ref c, loans);
        if (in_switch) {
            int option = typing.makeType(mut ref c.types, "Option", -1, c.types.rows[base].b, 0);
            return setType(mut ref c, e, option);
        }
        messages.report(mut ref c.errors, at, "map-index", "`map[key]` can be written only in `switch (ref ...)`.",
                        "Use `get(ref map, key)` to read, or `put(mut ref map, key, value)` to store.", "");
        return 0;
    }
    checkValue(ref p, mut ref c, right, 1);
    checker.endLoans(mut ref c, loans);
    if (kind == "List") { return setType(mut ref c, e, c.types.rows[base].a); }
    if (base > 0) {
        mut String fix = "";
        if (base == 7) { fix = "Use `chars` or `slice` for parts of a text."; }
        messages.reportTypes(mut ref c.errors, at, "not-a-list", "Only a list or a map has items.", ref fix, "",
                             typing.typeName(ref p, ref c.types, base));
    }
    return 0;
}

int binaryNumbers(ref syntax.Tree p, mut ref checker.Checker c, int e, int l, int r) {
    int left = p.exprs[e].left;
    int right = p.exprs[e].right;
    mut int wide = 1;
    if (l == 3 || r == 3) { wide = 3; } else if (l == 2 || r == 2) { wide = 2; }
    if (wide == 3 && ((l == 2 && !typing.isWholeLiteral(ref p, left))
                      || (r == 2 && !typing.isWholeLiteral(ref p, right)))) {
        messages.report(mut ref c.errors, p.exprs[e].at, "mixed-numbers",
                        "A `long` does not become a `double` automatically.", "Convert it with `toDouble(...)`.", "");
        return 0;
    }
    checker.fit(ref p, mut ref c, left, wide);
    checker.fit(ref p, mut ref c, right, wide);
    return wide;
}

boolean isPlainEnum(ref syntax.Tree p, ref typing.Types t, int id) {
    if (t.rows[id].kind != "enum") { return false; }
    for (int i = 0; i < typing.caseCount(ref p, ref t, id); i++) {
        if (typing.caseSize(ref p, ref t, id, i) > 0) { return false; }
    }
    return true;
}

// Does this operator work on bits? `op` may end with `=`.
public boolean isBitwise(ref String op) {
    return op != "&&" && op != "||" && op != "<=" && op != ">=" && op != "<" && op != ">"
        && orElse(find("&|^<>", slice(ref op, 0, 1)), -1) >= 0;
}
public boolean isShift(ref String op) { return slice(op + " ", 0, 2) == "<<" || slice(op + " ", 0, 2) == ">>"; }

// Checks the number of places that a value of this type is shifted by.
public void checkPlaces(ref syntax.Tree p, mut ref checker.Checker c, int places, int type) {
    checkValue(ref p, mut ref c, places, 1);
    switch (typing.wholeLiteral(ref p, places)) {
        case Some(digits) -> {
            long by = orElse(whole(ref digits), 0);
            if (by < 0 || by >= bitsOf(type)) {
                messages.reportTypes(mut ref c.errors, p.exprs[places].at, "bad-shift",
                                     "A value can be shifted by 0 up to one less than the number of its bits.",
                                     "An `int` has 32 bits and a `long` 64: convert with `toLong(...)` if you need more.", "",
                                     typing.typeName(ref p, ref c.types, type));
            }
        }
        case None -> { }
    }
}

Option<long> whole(ref String digits) {
    switch (parseLong(ref digits)) {
        case Ok(x) -> { return Some(x); }
        case Fail(message) -> { return None; }
    }
}

int bitsOf(int type) {
    if (type == 2) { return 64; }
    if (type == 4) { return 8; }
    return 32;
}

int checkBinary(ref syntax.Tree p, mut ref checker.Checker c, int e) {
    int left = p.exprs[e].left;
    int right = p.exprs[e].right;
    long at = p.exprs[e].at;
    String op = copy(ref p.exprs[e].op);
    if (op == "&&" || op == "||") {
        checkValue(ref p, mut ref c, left, 5);
        mut checker.State before = checker.save(ref c);
        checkValue(ref p, mut ref c, right, 5);
        checker.joinStates(mut ref before, checker.save(ref c));
        checker.restore(mut ref c, ref before);
        return 5;
    }
    int l = look(ref p, mut ref c, left, 0);
    int loans = c.loans.length;
    if (isShift(ref op) && (l == 1 || l == 2 || l == 4)) {
        mut int type = l;
        if (l == 4) { type = 1; }
        checker.fit(ref p, mut ref c, left, type);
        checkPlaces(ref p, mut ref c, right, type);
        return type;
    }
    if (l > 0 && !typing.isCopied(l)) { checker.lend(ref p, mut ref c, left, "read", 0); }
    int r = look(ref p, mut ref c, right, 0);
    checker.endLoans(mut ref c, loans);
    boolean equality = op == "==" || op == "!=";
    boolean compares = equality || op == "<" || op == "<=" || op == ">" || op == ">=";
    mut int result = 0;
    if (compares) { result = 5; }
    if (l == 0 || r == 0) { return result; }
    if (isBitwise(ref op) && (l == 3 || r == 3 || !typing.isNumber(l) || !typing.isNumber(r))) {
        mut String fix = "Only whole numbers have bits to work with.";
        if (l == 5 && r == 5) { fix = "For conditions, write `&&`, `||` or `!=`."; }
        messages.reportTypes(mut ref c.errors, at, "wrong-operands", "This operator does not work on these values.", ref fix,
                             typing.typeName(ref p, ref c.types, l), typing.typeName(ref p, ref c.types, r));
        return 0;
    }
    if (typing.isNumber(l) && typing.isNumber(r)) {
        int wide = binaryNumbers(ref p, mut ref c, e, l, r);
        if (compares) { return 5; }
        return wide;
    }
    if (l == 7 && r == 7 && (compares || op == "+")) {
        if (compares) { return 5; }
        return 7;
    }
    if (equality && l == r) {
        if (l == 5 || isPlainEnum(ref p, ref c.types, l) || typing.isKey(ref c.types, l)) { return 5; }
        mut String fix = "Compare their parts.";
        if (typing.caseCount(ref p, ref c.types, l) > 0) { fix = "Use a `switch`."; }
        if (typing.kindOf(ref c.types, l) == "any") { fix = "Write `<key T>` after the name of the function."; }
        messages.reportTypes(mut ref c.errors, at, "cannot-compare", "Values of this type cannot be compared.", ref fix,
                             "", typing.typeName(ref p, ref c.types, l));
        return 5;
    }
    if (op == "+" && (l == 7 || r == 7)) {
        messages.reportTypes(mut ref c.errors, at, "mixed-text", "Text can only be joined with text.",
                             "Convert the other value with `toString(...)`.", typing.typeName(ref p, ref c.types, l),
                             typing.typeName(ref p, ref c.types, r));
        return 7;
    }
    messages.reportTypes(mut ref c.errors, at, "wrong-operands", "This operator does not work on these values.", "",
                         typing.typeName(ref p, ref c.types, l), typing.typeName(ref p, ref c.types, r));
    return result;
}

void checkItems(ref syntax.Tree p, mut ref checker.Checker c, int e) {
    for (ref syntax.Item i : p.exprs[e].items) { checkValue(ref p, mut ref c, i.value, 0); }
}

int checkStruct(ref syntax.Tree p, mut ref checker.Checker c, int e, int want) {
    long at = p.exprs[e].at;
    String prefix = copy(ref p.exprs[e].prefix);
    if (p.exprs[e].text == "Map" && prefix == "") {
        if (p.exprs[e].items.length > 0) {
            messages.report(mut ref c.errors, at, "bad-map", "A map starts empty.",
                            "Write `Map {}`, and then use `put`.", "");
        }
        if (c.types.rows[want].kind == "Map") { return want; }
        if (want > 0) {
            checker.wrongType(ref p, mut ref c, at, want, "Map");
        } else {
            messages.report(mut ref c.errors, at, "needs-type", "The types of this map are not known here.",
                            "Put it in a variable first: `mut Map<String, int> m = Map {};`.", "");
        }
        return 0;
    }
    int d = checker.lookUp(ref c, ref c.structs, at, ref prefix, ref p.exprs[e].text);
    if (d < 0) {
        messages.report(mut ref c.errors, at, "unknown-type", "There is no struct with this name.",
                        "Declare it, or check the spelling.", ref p.exprs[e].text);
        List<String> names = checker.visible(ref p, ref c, "struct", at, ref prefix);
        messages.suggest(mut ref c.errors, at, ref p.exprs[e].text, ref names);
        checkItems(ref p, mut ref c, e);
        return 0;
    }
    checker.checkPublic(ref p, mut ref c.errors, at, ref prefix, d);
    for (ref syntax.Item i : p.exprs[e].items) {
        mut int type = -1;
        for (ref syntax.Param f : p.decls[d].params) {
            if (f.name == i.name && type < 0) { type = c.types.written[f.type]; }
        }
        if (type < 0) {
            messages.reportRelated(mut ref c.errors, i.at, "unknown-field", "This struct has no field with this name.",
                                   "", ref i.name, p.decls[d].at);
            messages.suggest(mut ref c.errors, i.at, ref i.name, fieldNames(ref p, d));
            type = 0;
        }
        checkValue(ref p, mut ref c, i.value, type);
    }
    for (ref syntax.Param f : p.decls[d].params) {
        mut boolean given = false;
        for (ref syntax.Item i : p.exprs[e].items) {
            if (i.name == f.name) { given = true; }
        }
        if (!given) {
            messages.reportRelated(mut ref c.errors, at, "missing-field", "Every field of a struct needs a value.", "",
                                   ref f.name, f.at);
            break;
        }
    }
    return typing.makeType(mut ref c.types, "struct", d, 0, 0);
}

int checkCase(ref syntax.Tree p, mut ref checker.Checker c, int e, int want) {
    long at = p.exprs[e].at;
    String name = copy(ref p.exprs[e].text);
    String owner = copy(ref p.exprs[e].owner);
    String prefix = copy(ref p.exprs[e].prefix);
    int count = p.exprs[e].items.length;
    mut int type = 0;
    if (owner == "" && prefix == "" && parser.isBuiltinCase(ref name)) {
        mut String kind = "Option";
        if (name == "Ok" || name == "Fail") { kind = "Result"; }
        if (c.types.rows[want].kind == kind) {
            type = want;
        } else if ((name == "Some" || name == "Ok") && count == 1) {
            int a = checkValue(ref p, mut ref c, p.exprs[e].items[0].value, 0);
            if (a == 0) { return 0; }
            return typing.makeType(mut ref c.types, kind, -1, a, 0);
        } else {
            if (want > 0) {
                checker.wrongType(ref p, mut ref c, at, want, ref name);
            } else {
                messages.report(mut ref c.errors, at, "needs-type", "The type of this value is not known here.",
                                "Put it in a variable first, such as `Option<int> x = None;`.", ref name);
            }
            checkItems(ref p, mut ref c, e);
            return 0;
        }
    } else {
        int d = checker.lookUp(ref c, ref c.enums, at, ref prefix, ref owner);
        if (d < 0) {
            if (owner != "") {
                messages.report(mut ref c.errors, at, "unknown-type", "There is no enum with this name.",
                                "Check the spelling.", ref owner);
                List<String> names = checker.visible(ref p, ref c, "enum", at, ref prefix);
                messages.suggest(mut ref c.errors, at, ref owner, ref names);
            } else {
                messages.report(mut ref c.errors, at, "bad-case", "A case is written with the name of its enum.",
                                "Write `Payment.Card(...)`.", ref name);
            }
            checkItems(ref p, mut ref c, e);
            return 0;
        }
        checker.checkPublic(ref p, mut ref c.errors, at, ref prefix, d);
        type = typing.makeType(mut ref c.types, "enum", d, 0, 0);
    }
    int which = typing.findCase(ref p, ref c.types, type, ref name);
    mut int size = 0;
    if (which < 0) {
        messages.reportTypes(mut ref c.errors, at, "unknown-case", "This enum has no case with this name.", "",
                             typing.typeName(ref p, ref c.types, type), ref name);
        suggestCase(ref p, mut ref c, at, type, ref name);
    } else {
        size = typing.caseSize(ref p, ref c.types, type, which);
    }
    for (int n = 0; n < count; n++) {
        mut int value = 0;
        if (n < size) { value = typing.caseValue(ref p, ref c.types, type, which, n); }
        checkValue(ref p, mut ref c, p.exprs[e].items[n].value, value);
    }
    if (which >= 0 && count != size) {
        messages.report(mut ref c.errors, at, "wrong-value-count", "This case carries another number of values.", "",
                        ref name);
    }
    return type;
}

// An argument that a function borrows with the mark `wanted`. It stays lent until the call.
int checkLent(ref syntax.Tree p, mut ref checker.Checker c, int e, ref String mark, int want, ref String wanted,
              int call) {
    if (!parser.isPlace(ref p, e)) { return look(ref p, mut ref c, e, want); }
    int type = checkPlace(ref p, mut ref c, e, false);
    if (type > 0 && mark == wanted) {
        if (wanted == "ref") {
            checker.use(ref p, mut ref c, e, "lend", call);
            checker.lend(ref p, mut ref c, e, "read", call);
        } else {
            checker.use(ref p, mut ref c, e, "lend to change", call);
            checker.lend(ref p, mut ref c, e, "argument", call);
        }
    }
    if (type > 0 && want > 0 && type != want) { checker.mismatch(ref p, mut ref c, p.exprs[e].at, want, type); }
    return type;
}

// An argument that is only looked at: text is lent with `ref`, and numbers are written without it.
int checkSeen(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Item a, int want, int call) {
    if (!parser.isPlace(ref p, a.value)) { return look(ref p, mut ref c, a.value, want); }
    int type = checkPlace(ref p, mut ref c, a.value, false);
    if (type == 0) { return 0; }
    if (typing.isCopied(type)) {
        if (a.mark != "") {
            messages.report(mut ref c.errors, a.at, "ref-not-needed", "Numbers and booleans are read without a mark.",
                            "Remove the `ref`.", "");
        }
        checker.use(ref p, mut ref c, a.value, "read", 0);
        checker.fit(ref p, mut ref c, a.value, want);
        return checker.valueType(ref c, a.value);
    }
    if (a.mark == "") {
        messages.report(mut ref c.errors, a.at, "missing-mark", "This function borrows its argument to read it.",
                        "Write `ref` before it.", "");
        return checkLent(ref p, mut ref c, a.value, "ref", want, "ref", call);
    }
    return checkLent(ref p, mut ref c, a.value, ref a.mark, want, "ref", call);
}

void wrongArgument(ref syntax.Tree p, mut ref checker.Checker c, int e, ref String wanted, int found) {
    if (found > 0) {
        messages.reportTypes(mut ref c.errors, p.exprs[e].at, "type-mismatch",
                             "This function does not work on values of this type.", "", ref wanted,
                             typing.typeName(ref p, ref c.types, found));
    }
}

// Checks argument `n` of a call to a built-in function that takes the value itself.
int argument(ref syntax.Tree p, mut ref checker.Checker c, int e, int n, int want) {
    return checkValue(ref p, mut ref c, p.exprs[e].items[n].value, want);
}

// The same for one that it borrows.
int lent(ref syntax.Tree p, mut ref checker.Checker c, int e, int n, int want, ref String mark, int call) {
    return checkLent(ref p, mut ref c, p.exprs[e].items[n].value, ref p.exprs[e].items[n].mark, want, ref mark, call);
}

int checkListCall(ref syntax.Tree p, mut ref checker.Checker c, int e, ref String f, int call) {
    mut int t = lent(ref p, mut ref c, e, 0, 0, "mut ref", call);
    if (typing.kindOf(ref c.types, t) != "List") {
        wrongArgument(ref p, mut ref c, p.exprs[e].items[0].value, "a list", t);
        t = 0;
    }
    int item = c.types.rows[t].a;
    if (f == "add") {
        argument(ref p, mut ref c, e, 1, item);
        return 6;
    }
    if (f == "removeLast") {
        if (item == 0) { return 0; }
        return typing.makeType(mut ref c.types, "Option", -1, item, 0);
    }
    if (f == "sort") {
        if (item != 0 && item != 7 && !typing.isNumber(item)) {
            messages.reportTypes(mut ref c.errors, p.exprs[e].at, "cannot-sort",
                                 "Only numbers and `String` can be sorted.",
                                 "Sort with a loop that calls `swap`.", "", typing.typeName(ref p, ref c.types, item));
        }
        return 6;
    }
    argument(ref p, mut ref c, e, 1, 1);
    if (f == "removeAt") { return item; }
    if (f == "swap") { argument(ref p, mut ref c, e, 2, 1); } else { argument(ref p, mut ref c, e, 2, item); }
    return 6;
}

int checkMapCall(ref syntax.Tree p, mut ref checker.Checker c, int e, ref String f, int call) {
    mut String mark = "ref";
    if (f == "put" || f == "remove") { mark = "mut ref"; }
    mut int t = lent(ref p, mut ref c, e, 0, 0, ref mark, call);
    if (typing.kindOf(ref c.types, t) != "Map") {
        wrongArgument(ref p, mut ref c, p.exprs[e].items[0].value, "a map", t);
        t = 0;
    }
    int key = c.types.rows[t].a;
    int value = c.types.rows[t].b;
    if (f == "keys") {
        if (key == 0) { return 0; }
        return typing.makeType(mut ref c.types, "List", -1, key, 0);
    }
    if (f == "put") {
        argument(ref p, mut ref c, e, 1, key);
        argument(ref p, mut ref c, e, 2, value);
        return 6;
    }
    checkSeen(ref p, mut ref c, ref p.exprs[e].items[1], key, call);
    if (f == "has") { return 5; }
    if (value == 0) { return 0; }
    return typing.makeType(mut ref c.types, "Option", -1, value, 0);
}

int checkOptionCall(ref syntax.Tree p, mut ref checker.Checker c, int e, ref String f, int call) {
    mut int t = argument(ref p, mut ref c, e, 0, 0);
    if (typing.kindOf(ref c.types, t) != "Option") {
        wrongArgument(ref p, mut ref c, p.exprs[e].items[0].value, "an Option", t);
        t = 0;
    }
    int value = c.types.rows[t].a;
    if (f == "orElse") {
        argument(ref p, mut ref c, e, 1, value);
        return value;
    }
    lent(ref p, mut ref c, e, 1, 7, "ref", call);
    if (f == "orFail" && value > 0) { return typing.makeType(mut ref c.types, "Result", -1, value, 0); }
    return value;
}

// Every built-in function that reads text, and nothing else.
int checkTextCall(ref syntax.Tree p, mut ref checker.Checker c, int e, ref String f, int call) {
    int bytes = typing.makeType(mut ref c.types, "List", -1, 4, 0);
    int texts = typing.makeType(mut ref c.types, "List", -1, 7, 0);
    mut int first = 7;
    if (f == "join") { first = texts; }
    if (f == "fromBytes") { first = bytes; }
    lent(ref p, mut ref c, e, 0, first, "ref", call);
    if (f == "slice") {
        argument(ref p, mut ref c, e, 1, 1);
        argument(ref p, mut ref c, e, 2, 1);
        return 7;
    }
    if (p.exprs[e].items.length > 1) { lent(ref p, mut ref c, e, 1, 7, "ref", call); }
    switch (ref f) {
        case "countBytes" -> { return 1; }
        case "countChars" -> { return 1; }
        case "split" -> { return texts; }
        case "chars" -> { return texts; }
        case "join" -> { return 7; }
        case "trim" -> { return 7; }
        case "toBytes" -> { return bytes; }
        case "find" -> { return typing.makeType(mut ref c.types, "Option", -1, 1, 0); }
        case "fromBytes" -> { return typing.makeType(mut ref c.types, "Result", -1, 7, 0); }
        case "parseInt" -> { return typing.makeType(mut ref c.types, "Result", -1, 1, 0); }
        case "parseLong" -> { return typing.makeType(mut ref c.types, "Result", -1, 2, 0); }
        default -> { return typing.makeType(mut ref c.types, "Result", -1, 3, 0); }
    }
}

int checkBuiltin(ref syntax.Tree p, mut ref checker.Checker c, int e, int call) {
    String f = copy(ref p.exprs[e].text);
    String form = checker.rawForm(ref f);
    if (form != "") {
        List<String> parts = split(ref form, ">");
        List<String> letters = chars(ref parts[0]);
        for (int i = 0; i < letters.length; i++) {
            if (letters[i] == "x") {
                checkLent(ref p, mut ref c, p.exprs[e].items[i].value, "ref", 0, "ref", call);
            } else {
                argument(ref p, mut ref c, e, i, checker.rawType(ref letters[i]));
            }
        }
        return checker.rawType(ref parts[1]);
    }
    if (f == "readInput") { return typing.makeType(mut ref c.types, "Result", -1, 7, 0); }
    if (f == "readBytes") {
        int bytes = typing.makeType(mut ref c.types, "List", -1, 4, 0);
        return typing.makeType(mut ref c.types, "Result", -1, bytes, 0);
    }
    if (slice(f + "   ", 0, 3) == "net") {        // only the library can call these: see checker.libraryMarks
        if (f == "netTime") { return 2; }
        int bytes = typing.makeType(mut ref c.types, "List", -1, 4, 0);
        if (f == "netReady") {
            int numbers = typing.makeType(mut ref c.types, "List", -1, 1, 0);
            lent(ref p, mut ref c, e, 0, numbers, "ref", call);
            argument(ref p, mut ref c, e, 1, 1);
            return typing.makeType(mut ref c.types, "Result", -1, numbers, 0);
        }
        argument(ref p, mut ref c, e, 0, 1);
        if (f == "netRead") {
            argument(ref p, mut ref c, e, 1, 1);
            return typing.makeType(mut ref c.types, "Option", -1, bytes, 0);
        }
        if (f == "netWrite") {
            lent(ref p, mut ref c, e, 1, bytes, "ref", call);
            argument(ref p, mut ref c, e, 2, 1);
            return 1;
        }
        if (f == "netAccept") { return typing.makeType(mut ref c.types, "Option", -1, 1, 0); }
        if (f == "netListen") { return typing.makeType(mut ref c.types, "Result", -1, 1, 0); }
        return 6;
    }
    if (f == "print") {
        int t = checkSeen(ref p, mut ref c, ref p.exprs[e].items[0], 0, call);
        if (!typing.isCopied(t) && t != 7) {
            wrongArgument(ref p, mut ref c, p.exprs[e].items[0].value, "a number, a boolean or a String", t);
        }
        return 6;
    }
    if (f == "writeBytes") {
        int bytes = typing.makeType(mut ref c.types, "List", -1, 4, 0);
        lent(ref p, mut ref c, e, 0, bytes, "ref", call);
        return 6;
    }
    if (f == "toString") {
        int t = argument(ref p, mut ref c, e, 0, 0);
        if (!typing.isCopied(t)) {
            wrongArgument(ref p, mut ref c, p.exprs[e].items[0].value, "a number or a boolean", t);
        }
        return 7;
    }
    if (f == "toInt" || f == "toLong" || f == "toDouble" || f == "toByte") {
        int t = argument(ref p, mut ref c, e, 0, 0);
        if (!typing.isNumber(t)) { wrongArgument(ref p, mut ref c, p.exprs[e].items[0].value, "a number", t); }
        if (f == "toInt") { return 1; }
        if (f == "toLong") { return 2; }
        if (f == "toDouble") { return 3; }
        return 4;
    }
    if (f == "copy") { return lent(ref p, mut ref c, e, 0, 0, "ref", call); }
    if (f == "stop") {
        lent(ref p, mut ref c, e, 0, 7, "ref", call);
        return 6;
    }
    if (f == "add" || f == "insert" || f == "removeLast" || f == "removeAt" || f == "swap"
        || f == "sort") {
        return checkListCall(ref p, mut ref c, e, ref f, call);
    }
    if (f == "put" || f == "get" || f == "has" || f == "remove" || f == "keys") {
        return checkMapCall(ref p, mut ref c, e, ref f, call);
    }
    if (f == "orElse" || f == "orStop" || f == "orFail") {
        return checkOptionCall(ref p, mut ref c, e, ref f, call);
    }
    return checkTextCall(ref p, mut ref c, e, ref f, call);
}

// Checks argument `n` of a call to function `f`. `want` is 0 if its type is not known yet.
int checkArgument(ref syntax.Tree p, mut ref checker.Checker c, int e, int f, int n, int want, int call) {
    int value = p.exprs[e].items[n].value;
    String mark = copy(ref p.decls[f].params[n].mark);
    if (mark == "ref" || mark == "mut ref") { return lent(ref p, mut ref c, e, n, want, ref mark, call); }
    if (p.exprs[e].items[n].mark == "" || !parser.isPlace(ref p, value)) {
        return checkValue(ref p, mut ref c, value, want);
    }
    return checkPlace(ref p, mut ref c, value, false);
}

// The function that an argument names, or -1 after an error.
int namedFunction(ref syntax.Tree p, mut ref checker.Checker c, int value) {
    long at = p.exprs[value].at;
    String name = copy(ref p.exprs[value].text);
    String prefix = copy(ref p.exprs[value].prefix);
    if (p.exprs[value].kind != "name") {
        messages.report(mut ref c.errors, at, "needs-function", "The name of a function was expected here.",
                        "Declare a function and pass its name, without `(`.", "");
        return -1;
    }
    if (p.exprs[value].callee >= 0) { return p.exprs[value].callee; }
    if (prefix == "" && has(ref c.function_params, ref name)) {
        return orElse(get(ref c.function_params, ref name), -1);
    }
    int g = checker.lookUp(ref c, ref c.functions, at, ref prefix, ref name);
    if (g < 0) {
        messages.report(mut ref c.errors, at, "unknown-function", "There is no function with this name to pass.",
                        "Declare it. A built-in function cannot be passed, but one of your own can call it.", ref name);
        messages.suggest(mut ref c.errors, at, ref name,
                         checker.visible(ref p, ref c, "function", at, ref prefix));
        return -1;
    }
    checker.checkPublic(ref p, mut ref c.errors, at, ref prefix, g);
    mut boolean open = p.decls[g].type_params.length > 0;
    for (ref syntax.Param param : p.decls[g].params) { open = open || param.decl >= 0; }
    for (ref syntax.Contract k : p.decls[g].contracts) { open = open || !k.ensures_; }
    if (open) {
        messages.reportRelated(mut ref c.errors, at, "cannot-pass",
                               "A function with a `requires`, a `<T>` or functions of its own cannot be passed.",
                               "Pass one that calls it.", ref name, p.decls[g].at);
        return -1;
    }
    return g;
}

// The form of a function for an error, such as `boolean (ref Item, ref Item)`, with the types that are known.
String formOf(ref syntax.Tree p, mut ref checker.Checker c, int g, int f, ref List<int> known) {
    mut List<String> parts = [];
    for (ref syntax.Param param : p.decls[g].params) {
        String type = formType(ref p, mut ref c, param.type, f, ref known);
        if (param.mark == "" || param.mark == "mut") {
            add(mut ref parts, type);
        } else {
            add(mut ref parts, param.mark + " " + type);
        }
    }
    return formType(ref p, mut ref c, p.decls[g].result, f, ref known) + " (" + join(ref parts, ", ") + ")";
}

String formType(ref syntax.Tree p, mut ref checker.Checker c, int node, int f, ref List<int> known) {
    int pattern = c.types.written[node];
    int type = typing.fill(mut ref c.types, pattern, f, ref known);
    if (type == 0) { return typing.typeName(ref p, ref c.types, pattern); }
    return typing.typeName(ref p, ref c.types, type);
}

boolean sameMark(ref String a, ref String b) {
    return a == b || ((a == "" || a == "mut") && (b == "" || b == "mut"));
}

// Checks argument `n`, which must name a function of the form that `f` asks for. Returns the function, or -1.
int checkPassed(ref syntax.Tree p, mut ref checker.Checker c, int e, int f, int n, mut ref List<int> known) {
    int value = p.exprs[e].items[n].value;
    int wanted = p.decls[f].params[n].decl;
    int g = namedFunction(ref p, mut ref c, value);
    if (g < 0) { return -1; }
    mut boolean same = p.decls[g].params.length == p.decls[wanted].params.length;
    for (int k = 0; same && k < p.decls[g].params.length; k++) {
        int pattern = c.types.written[p.decls[wanted].params[k].type];
        int found = c.types.written[p.decls[g].params[k].type];
        if (pattern == 0 || found == 0) { return -1; }          // this was reported already
        same = sameMark(ref p.decls[wanted].params[k].mark, ref p.decls[g].params[k].mark)
            && typing.learn(ref c.types, pattern, found, f, mut ref known);
    }
    int pattern = c.types.written[p.decls[wanted].result];
    int found = c.types.written[p.decls[g].result];
    if (pattern == 0 || found == 0) { return -1; }
    if (!same || !typing.learn(ref c.types, pattern, found, f, mut ref known)) {
        String asked = formOf(ref p, mut ref c, wanted, f, ref known);
        String given = formOf(ref p, mut ref c, g, f, ref known);
        messages.reportTypes(mut ref c.errors, p.exprs[value].at, "wrong-function",
                             "This function does not have the form that is asked for.",
                             "The types and the marks must be exactly the same.", ref asked, ref given);
        return -1;
    }
    if (c.in_contract) {
        add(mut ref c.todos, checker.Todo { call: e, to: g });
    } else {                                // whoever passes a function may as well call it
        add(mut ref c.callees[c.current], g);
    }
    return g;
}

boolean isOpen(ref syntax.Tree p, int f) {
    if (p.decls[f].type_params.length > 0) { return true; }
    for (ref syntax.Param param : p.decls[f].params) {
        if (param.decl >= 0) { return true; }
    }
    return false;
}

// A call to a function for any type, or one that is given functions. Each `T` is what the first argument that mentions it says, or else what the
// wanted type says. Returns the type of the result, or 0 after an error.
int checkOpenCall(ref syntax.Tree p, mut ref checker.Checker c, int e, int f, int want, int call) {
    long at = p.exprs[e].at;
    int params = p.decls[f].type_params.length;
    mut List<int> known = [];
    for (int k = 0; k < params; k++) { add(mut ref known, 0); }
    mut boolean good = true;
    mut List<int> passed = [];
    for (int n = 0; n < p.decls[f].params.length; n++) {
        if (p.decls[f].params[n].decl >= 0) {
            int g = checkPassed(ref p, mut ref c, e, f, n, mut ref known);
            if (g < 0) { good = false; } else { add(mut ref passed, g); }
            continue;
        }
        int pattern = c.types.written[p.decls[f].params[n].type];
        int type = typing.fill(mut ref c.types, pattern, f, ref known);
        int found = checkArgument(ref p, mut ref c, e, f, n, type, call);
        if (found == 0) {
            good = false;
        } else if (type == 0 && pattern > 0 && !typing.learn(ref c.types, pattern, found, f, mut ref known)) {
            checker.mismatch(ref p, mut ref c, p.exprs[p.exprs[e].items[n].value].at, pattern, found);
            good = false;
        }
    }
    int result = c.types.written[p.decls[f].result];
    if (!good || result == 0) { return 0; }
    if (want > 0 && want != 6 && typing.fill(mut ref c.types, result, f, ref known) == 0
        && !typing.learn(ref c.types, result, want, f, mut ref known)) {
        checker.mismatch(ref p, mut ref c, at, want, result);
        return 0;
    }
    for (int k = 0; k < params; k++) {
        if (known[k] == 0) {
            messages.report(mut ref c.errors, at, "needs-type", "The type that this call is for is not known here.",
                            "Put the result in a variable first, because its type is always written.",
                            ref p.decls[f].type_params[k].name);
            return 0;
        }
        if (p.decls[f].type_params[k].key && !typing.isKey(ref c.types, known[k])) {
            checker.badKey(ref p, mut ref c, at, known[k]);
            return 0;
        }
    }
    // Inside another function of this kind, all this is known only once that one is copied.
    if (!isOpen(ref p, c.current)) {
        add(mut ref c.wants, checker.Want { call: e, to: f, types: copy(ref known), functions: passed });
    }
    return typing.fill(mut ref c.types, result, f, ref known);
}

int checkCall(ref syntax.Tree p, mut ref checker.Checker c, int e, int want) {
    int loans = c.loans.length;
    c.calls += 1;
    int call = c.calls;
    int f = checker.calledFunction(ref p, ref c, e);
    mut int result = 0;
    if (has(ref c.bad, e)) {        // already reported: look at the arguments only for mistakes inside them
        for (ref syntax.Item a : p.exprs[e].items) {
            if (parser.isPlace(ref p, a.value)) {
                checkPlace(ref p, mut ref c, a.value, false);
            } else {
                checkValue(ref p, mut ref c, a.value, 0);
            }
        }
        if (f >= 0 && !isOpen(ref p, f)) { result = c.types.written[p.decls[f].result]; }
    } else if (f >= 0) {
        if (isOpen(ref p, f)) {
            result = checkOpenCall(ref p, mut ref c, e, f, want, call);
        } else {
            for (int n = 0; n < p.decls[f].params.length; n++) {
                int type = c.types.written[p.decls[f].params[n].type];
                checkArgument(ref p, mut ref c, e, f, n, type, call);
            }
            result = c.types.written[p.decls[f].result];
        }
        if (c.in_contract) {
            add(mut ref c.todos, checker.Todo { call: e, to: f });
        } else {
            add(mut ref c.callees[c.current], f);
        }
    } else {
        String name = copy(ref p.exprs[e].text);
        if (name == "print" || name == "readInput" || name == "readBytes" || name == "writeBytes"
            || slice(name + "   ", 0, 3) == "net") {
            if (c.in_contract) {
                messages.report(mut ref c.errors, p.exprs[e].at, "contract-changes",
                                "A contract cannot print or read input.", "", ref name);
            }
            c.acts[c.current] = true;
        }
        result = checkBuiltin(ref p, mut ref c, e, call);
    }
    checker.endLoans(mut ref c, loans);
    return result;
}

public int resultOf(ref syntax.Tree p, ref checker.Checker c) { return c.types.written[p.decls[c.current].result]; }

int checkTry(ref syntax.Tree p, mut ref checker.Checker c, int e) {
    long at = p.exprs[e].at;
    int t = checkValue(ref p, mut ref c, p.exprs[e].left, 0);
    if (c.in_contract) {
        messages.report(mut ref c.errors, at, "bad-contract", "A contract cannot use `?`.",
                        "Use `ensures case Ok(x) -> ...`.", "");
        return 0;
    }
    if (typing.kindOf(ref c.types, resultOf(ref p, ref c)) != "Result") {
        messages.reportRelated(mut ref c.errors, at, "bad-question",
                               "`?` works only in a function that returns a `Result`.",
                               "Return a `Result`, or handle the failure with a `switch`.", "", p.decls[c.current].at);
    }
    if (t == 0) { return 0; }
    if (typing.kindOf(ref c.types, t) != "Result") {
        mut String fix = "";
        if (typing.kindOf(ref c.types, t) == "Option") { fix = "Write `orFail(option, \"message\")?`."; }
        messages.reportTypes(mut ref c.errors, at, "bad-question", "`?` works only on a `Result`.", ref fix, "Result",
                             typing.typeName(ref p, ref c.types, t));
        return 0;
    }
    return c.types.rows[t].a;
}

void movePart(mut ref checker.Checker c, long at) {
    messages.report(mut ref c.errors, at, "move-part", "A field or an item cannot be given away by naming it.",
                    "Lend it with `ref`, or write `copy(ref ...)`.", "");
}

int checkStored(ref syntax.Tree p, mut ref checker.Checker c, int e, boolean taken) {
    long at = p.exprs[e].at;
    int type = checkPlace(ref p, mut ref c, e, false);
    if (type == 0) { return 0; }
    boolean moves = taken && !typing.isCopied(type);
    if (!parser.isPlace(ref p, e)) {
        if (moves) { movePart(mut ref c, at); }
        return type;
    }
    if (!moves) {
        checker.use(ref p, mut ref c, e, "read", 0);
    } else if (p.exprs[e].kind != "name") {
        checker.use(ref p, mut ref c, e, "read", 0);
        movePart(mut ref c, at);
    } else {
        int v = checker.findVar(ref c, ref p.exprs[e].text);
        if (c.vars[v].borrowed) {
            messages.reportRelated(mut ref c.errors, at, "move-borrowed",
                                   "This value was only lent, so it cannot be given away.",
                                   "Lend it on with `ref`, or write `copy(ref ...)`.", ref p.exprs[e].text,
                                   c.vars[v].at);
        } else {
            checker.use(ref p, mut ref c, e, "move", 0);
        }
    }
    return type;
}

int checkLiteral(ref syntax.Tree p, mut ref checker.Checker c, int e) {
    if (p.exprs[e].op == "whole number") {
        String digits = lexer.withoutMarks(ref p.exprs[e].text);
        if (typing.literalFits(ref digits, 1)) { return 1; }
        if (typing.literalFits(ref digits, 2)) { return 2; }
        messages.report(mut ref c.errors, p.exprs[e].at, "bad-number", "This number does not fit in a `long`.", "",
                        ref p.exprs[e].text);
        return 0;
    }
    if (p.exprs[e].op == "number") { return 3; }
    if (p.exprs[e].op == "text") { return 7; }
    return 5;
}

int checkList(ref syntax.Tree p, mut ref checker.Checker c, int e, int want) {
    long at = p.exprs[e].at;
    mut int item = 0;
    if (typing.kindOf(ref c.types, want) == "List") { item = c.types.rows[want].a; }
    if (p.exprs[e].items.length == 0 && item == 0) {
        if (want > 0) {
            checker.wrongType(ref p, mut ref c, at, want, "List");
        } else {
            messages.report(mut ref c.errors, at, "needs-type", "The type of this empty list is not known here.",
                            "Put it in a variable first: `List<int> a = [];`.", "");
        }
    }
    for (ref syntax.Item i : p.exprs[e].items) {
        int t = checkValue(ref p, mut ref c, i.value, item);
        if (item == 0) { item = t; }
    }
    if (item == 0) { return 0; }
    return typing.makeType(mut ref c.types, "List", -1, item, 0);
}

int checkUnary(ref syntax.Tree p, mut ref checker.Checker c, int e) {
    int left = p.exprs[e].left;
    if (p.exprs[e].op == "!") {
        checkValue(ref p, mut ref c, left, 5);
        return 5;
    }
    switch (typing.wholeLiteral(ref p, e)) {
        case Some(digits) -> {
            mut int type = 2;
            if (typing.literalFits(ref digits, 1)) { type = 1; }
            return setType(mut ref c, left, type);
        }
        case None -> { }
    }
    int type = checkValue(ref p, mut ref c, left, 0);
    if (type == 4) {
        c.expr_to[left] = 1;
        return 1;
    }
    if (type > 0 && (!typing.isNumber(type) || (type == 3 && p.exprs[e].op == "~"))) {
        messages.reportTypes(mut ref c.errors, p.exprs[e].at, "wrong-operands",
                             "This operator does not work on this value.",
                             "", "a number", typing.typeName(ref p, ref c.types, type));
        return 0;
    }
    return type;
}

// Finds the type of `e` and stores it. `taken` says whether the value is given away or only looked at.
public int checkExpr(ref syntax.Tree p, mut ref checker.Checker c, int e, int want, boolean taken) {
    mut int type = 0;
    switch (ref p.exprs[e].kind) {
        case "literal" -> { type = checkLiteral(ref p, mut ref c, e); }
        case "call" -> { type = checkCall(ref p, mut ref c, e, want); }
        case "struct" -> { type = checkStruct(ref p, mut ref c, e, want); }
        case "case" -> { type = checkCase(ref p, mut ref c, e, want); }
        case "try" -> { type = checkTry(ref p, mut ref c, e); }
        case "binary" -> { type = checkBinary(ref p, mut ref c, e); }
        case "unary" -> { type = checkUnary(ref p, mut ref c, e); }
        case "list" -> { type = checkList(ref p, mut ref c, e, want); }
        default -> { type = checkStored(ref p, mut ref c, e, taken); }
    }
    if (type == 6 && want != 6) {
        messages.report(mut ref c.errors, p.exprs[e].at, "no-value",
                        "This function returns nothing, so there is no value to use.", "", ref p.exprs[e].text);
        type = 0;
    }
    return setType(mut ref c, e, type);
}
