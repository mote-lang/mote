// Native code, part 1: from expressions to simple operations.

import messages;
import lexer;
import syntax;
import typing;
import check/checker;
import check/expressions;
import native/emit;
import native/machine;

// ---- Expressions ----

public int nativeType(ref emit.Native n, int e) { return n.c.expr_type[e]; }

void atLine(ref syntax.Tree p, mut ref emit.Native n, int e) {
    if (!n.quiet) { n.line = messages.codeLine(p.exprs[e].at); }
}

int nativeVar(ref emit.Native n, ref String name) {
    for (int i = n.vars.length - 1; i >= 0; i--) {
        if (n.vars[i].name == name) { return i; }
    }
    stop("the checker found every variable");
}

public void addNativeVar(mut ref emit.Native n, ref String name, int type, ref emit.Spot spot) {
    add(mut ref n.vars, emit.NativeVar { name: copy(ref name), type: type, spot: copy(ref spot) });
}

// The bits of a number that is not negative. Halving and doubling are exact, so nothing is lost.
long realBits(double value) {
    if (value == 0) { return 0; }
    if (value > 0 && value / 2 == value) { return 9218868437227405312; }
    mut double x = value;
    mut int exponent = 1075;
    while (x >= 9007199254740992.0) {
        x = x / 2;
        exponent += 1;
    }
    while (x < 4503599627370496.0 && exponent > 1) {
        x = x * 2;
        exponent -= 1;
    }
    long whole = toLong(x);
    if (whole < 4503599627370496) { return whole; }
    return whole + (toLong(exponent) - 1) * 4503599627370496;
}

List<byte> literalBytes(ref String source) {
    List<byte> all = toBytes(ref source);
    mut List<byte> bytes = [];
    mut boolean escaped = false;
    for (int i = 1; i < all.length - 1; i++) {
        byte b = all[i];
        if (escaped) {
            escaped = false;
            if (b == 110) { add(mut ref bytes, 10); }           // \n
            else if (b == 116) { add(mut ref bytes, 9); }       // \t
            else if (b == 114) { add(mut ref bytes, 13); }      // \r
            else { add(mut ref bytes, b); }
        } else if (b == 92) {
            escaped = true;
        } else {
            add(mut ref bytes, b);
        }
    }
    return bytes;
}

// Where a literal is in the data: 16 bytes that form a String, and then its text.
public int textAddress(mut ref emit.Native n, ref String source) {
    mut int at = orElse(get(ref n.texts, ref source), -1);
    if (at < 0) {
        List<byte> bytes = literalBytes(ref source);
        at = n.data.length;
        put(mut ref n.texts, copy(ref source), at);
        machine.addNumber(mut ref n.data, machine.dataBase(n.linux) + at + 16, 8);
        machine.addNumber(mut ref n.data, bytes.length, 8);
        for (byte b : bytes) { add(mut ref n.data, b); }
        while (n.data.length % 8 != 0) { add(mut ref n.data, 0); }
    }
    int t = emit.newTemp(mut ref n);
    emit.op(mut ref n, emit.Op.Text, t, -1, -1, at);
    return t;
}

boolean isText(ref syntax.Tree p, ref emit.Native n, int e) {
    return p.exprs[e].kind == "literal" && nativeType(ref n, e) == 7;
}

public emit.Spot nativePlace(ref syntax.Tree p, mut ref emit.Native n, int e) {
    if (p.exprs[e].kind == "name") {
        int v = nativeVar(ref n, ref p.exprs[e].text);
        return copy(ref n.vars[v].spot);
    }
    if (isText(ref p, ref n, e)) {
        int address = textAddress(mut ref n, ref p.exprs[e].text);
        return emit.behind(address, 0);
    }
    if (!expressions.isStored(ref p, e)) {
        int value = nativeValue(ref p, mut ref n, e);
        return emit.inCell(value);
    }
    int left = p.exprs[e].left;
    int type = nativeType(ref n, left);
    emit.Spot base = nativePlace(ref p, mut ref n, left);
    if (p.exprs[e].kind == "field") {
        String kind = typing.kindOf(ref n.c.types, type);
        if (kind == "Map") { return emit.moved(ref base, 32); }
        if (kind != "struct") { return emit.moved(ref base, 8); }
        List<int> types = emit.fieldTypes(ref p, ref n, type);
        mut int k = 0;
        for (int i = 0; i < types.length; i++) {
            if (p.decls[n.c.types.rows[type].decl].params[i].name == p.exprs[e].text) { k = i; }
        }
        return emit.moved(ref base, emit.spaceOf(ref p, ref n, ref types, k, types[k]));
    }
    int index = nativeDirect(ref p, mut ref n, p.exprs[e].right);
    int length = emit.loadPart(mut ref n, ref base, 8, 4);
    atLine(ref p, mut ref n, e);
    emit.op(mut ref n, emit.Op.Bounds, -1, index, length, 0);
    int start = emit.loadPart(mut ref n, ref base, 0, 8);
    int item = emit.newTemp(mut ref n);
    emit.op(mut ref n, emit.Op.Item, item, index, start, emit.sizeOf(ref p, ref n, nativeType(ref n, e)));
    return emit.behind(item, 0);
}

// The address of a value that is only looked at.
public int nativeRef(ref syntax.Tree p, mut ref emit.Native n, int e) {
    if (isText(ref p, ref n, e) || (expressions.isStored(ref p, e) && n.c.expr_to[e] == 0)) {
        emit.Spot place = nativePlace(ref p, mut ref n, e);
        return emit.addressOf(mut ref n, ref place);
    }
    int value = nativeValue(ref p, mut ref n, e);
    return emit.addressOfValue(mut ref n, value, checker.valueType(ref n.c, e));
}

boolean hasCall(ref syntax.Tree p, int e) {
    if (e < 0) { return false; }
    if (p.exprs[e].kind == "call") { return true; }
    for (ref syntax.Item i : p.exprs[e].items) {
        if (hasCall(ref p, i.value)) { return true; }
    }
    return hasCall(ref p, p.exprs[e].left) || hasCall(ref p, p.exprs[e].right);
}

// The value of an expression that is used before anything else can happen. A variable that is a number
// need not be copied then.
public int nativeDirect(ref syntax.Tree p, mut ref emit.Native n, int e) {
    if (p.exprs[e].kind == "name" && n.c.expr_to[e] == 0 && typing.isCopied(nativeType(ref n, e))) {
        int v = nativeVar(ref n, ref p.exprs[e].text);
        if (!n.vars[v].spot.pointer && n.cells[n.vars[v].spot.cell].width > 0) { return n.vars[v].spot.cell; }
    }
    return nativeValue(ref p, mut ref n, e);
}

// The left one of two operands.
int nativeLeft(ref syntax.Tree p, mut ref emit.Native n, int e, int right) {
    if (hasCall(ref p, right)) { return nativeValue(ref p, mut ref n, e); }
    return nativeDirect(ref p, mut ref n, e);
}

int comparison(ref String op) {
    switch (ref op) {
        case "==" -> { return 0; }
        case "!=" -> { return 1; }
        case "<" -> { return 2; }
        case "<=" -> { return 3; }
        case ">" -> { return 4; }
        case ">=" -> { return 5; }
        default -> { return -1; }
    }
}

// Goes to `target` if the condition is `want`, and otherwise on.
public void nativeJump(ref syntax.Tree p, mut ref emit.Native n, int e, boolean want, int target) {
    int owned = n.owned.length;
    int l = p.exprs[e].left;
    int r = p.exprs[e].right;
    String o = copy(ref p.exprs[e].op);
    if (p.exprs[e].kind == "unary" && o == "!") {
        nativeJump(ref p, mut ref n, l, !want, target);
        return;
    }
    if (p.exprs[e].kind == "binary") {
        if (o == "&&" || o == "||") {
            boolean decides = o == "||";            // the value of the left side that decides alone
            if (want == decides) {
                nativeJump(ref p, mut ref n, l, want, target);
                nativeJump(ref p, mut ref n, r, want, target);
            } else {
                int skip = emit.newLabel(mut ref n);
                nativeJump(ref p, mut ref n, l, decides, skip);
                nativeJump(ref p, mut ref n, r, want, target);
                emit.label(mut ref n, skip);
            }
            return;
        }
        int type = checker.valueType(ref n.c, l);
        if (typing.isCopied(type) && type != 3 && checker.valueType(ref n.c, r) != 3) {
            int a = nativeLeft(ref p, mut ref n, l, r);
            int b = nativeDirect(ref p, mut ref n, r);
            mut int how = comparison(ref o);
            if (n.owned.length == owned) {
                if (!want) {
                    if (how < 2) { how = 1 - how; } else { how = 7 - how; }
                }
                emit.op(mut ref n, emit.Op.JumpCompare, how, a, b, target);
                return;
            }
            int t = emit.newTemp(mut ref n);
            emit.op(mut ref n, emit.Op.Compare, t, a, b, how);
            emit.nativeRelease(ref p, mut ref n, owned);
            jumpOn(mut ref n, t, want, target);
            return;
        }
    }
    mut int value = nativeDirect(ref p, mut ref n, e);
    emit.nativeRelease(ref p, mut ref n, owned);
    if (value < 0) {
        int t = emit.newTemp(mut ref n);
        emit.op(mut ref n, emit.Op.Set, t, value, -1, 0);
        value = t;
    }
    jumpOn(mut ref n, value, want, target);
}

void jumpOn(mut ref emit.Native n, int value, boolean want, int target) {
    if (want) {
        emit.op(mut ref n, emit.Op.JumpIf, -1, value, -1, target);
    } else {
        emit.op(mut ref n, emit.Op.JumpUnless, -1, value, -1, target);
    }
}

int nativeLogic(ref syntax.Tree p, mut ref emit.Native n, int e) {
    int t = emit.newCell(mut ref n, 1, 8, false);
    int done = emit.newLabel(mut ref n);
    boolean decides = p.exprs[e].op == "||";
    int first = nativeValue(ref p, mut ref n, p.exprs[e].left);
    emit.set(mut ref n, t, first);
    jumpOn(mut ref n, t, decides, done);
    int owned = n.owned.length;
    int second = nativeValue(ref p, mut ref n, p.exprs[e].right);
    emit.set(mut ref n, t, second);
    emit.nativeRelease(ref p, mut ref n, owned);
    emit.label(mut ref n, done);
    return t;
}

String operatorName(ref String op) {
    switch (slice(ref op, 0, 1)) {
        case "+" -> { return "add"; }
        case "-" -> { return "sub"; }
        case "*" -> { return "mul"; }
        case "/" -> { return "div"; }
        default -> { return "rem"; }
    }
}

// Works on bits. The result of a shift to the left keeps only the bits that its type has.
void bitwise(mut ref emit.Native n, ref String o, int d, int a, int b, int width) {
    switch (slice(ref o, 0, 1)) {
        case "&" -> { emit.op(mut ref n, emit.Op.Wrap, d, a, b, 2); }
        case "|" -> { emit.op(mut ref n, emit.Op.Wrap, d, a, b, 4); }
        case "^" -> { emit.op(mut ref n, emit.Op.Wrap, d, a, b, 1); }
        default -> {
            mut boolean certain = false;
            if (b < 0) {
                long places = n.constants[-1 - b];
                certain = places >= 0 && places < 8 * width;
            }
            if (!certain) {
                int bits = emit.constant(mut ref n, 8 * width);
                int unit = emit.runtimeUnit(mut ref n, "$badShift");
                emit.op(mut ref n, emit.Op.Bounds, -1, b, bits, unit);
            }
            if (slice(ref o, 0, 1) == ">") {
                emit.op(mut ref n, emit.Op.Wrap, d, a, b, 6);
                return;
            }
            emit.op(mut ref n, emit.Op.Wrap, d, a, b, 5);
            if (width == 1) {
                int most = emit.constant(mut ref n, 255);
                emit.op(mut ref n, emit.Op.Wrap, d, d, most, 2);
            }
            if (width == 4) {
                int unused = emit.constant(mut ref n, 0);
                emit.op(mut ref n, emit.Op.Wrap, d, d, unused, 7);
            }
        }
    }
}

public void arithmetic(mut ref emit.Native n, ref String o, int d, int a, int b, int type) {
    if (expressions.isBitwise(ref o)) {
        bitwise(mut ref n, ref o, d, a, b, emit.widthOf(type));
        return;
    }
    String kind = operatorName(ref o);
    if (type == 3) {
        if (kind == "add") { emit.op(mut ref n, emit.Op.Real, d, a, b, 0); }
        if (kind == "sub") { emit.op(mut ref n, emit.Op.Real, d, a, b, 1); }
        if (kind == "mul") { emit.op(mut ref n, emit.Op.Real, d, a, b, 2); }
        if (kind == "div") { emit.op(mut ref n, emit.Op.Real, d, a, b, 3); }
        if (kind == "rem") { emit.op(mut ref n, emit.Op.RealRemainder, d, a, b, 0); }
        return;
    }
    int width = emit.widthOf(type);
    if (kind == "add") { emit.op(mut ref n, emit.Op.Add, d, a, b, width); }
    if (kind == "sub") { emit.op(mut ref n, emit.Op.Subtract, d, a, b, width); }
    if (kind == "mul") { emit.op(mut ref n, emit.Op.Multiply, d, a, b, width); }
    if (kind == "div") { emit.op(mut ref n, emit.Op.Divide, d, a, b, width); }
    if (kind == "rem") { emit.op(mut ref n, emit.Op.Remainder, d, a, b, width); }
}

int nativeBinary(ref syntax.Tree p, mut ref emit.Native n, int e) {
    int l = p.exprs[e].left;
    int r = p.exprs[e].right;
    String o = copy(ref p.exprs[e].op);
    if (o == "&&" || o == "||") { return nativeLogic(ref p, mut ref n, e); }
    int type = nativeType(ref n, l);
    int how = comparison(ref o);
    if (type == 7) {
        if (o == "+" && !expressions.isStored(ref p, l) && p.exprs[l].kind != "literal") {
            int left = nativeValue(ref p, mut ref n, l);        // nobody else has this text, so add to it
            int right = nativeRef(ref p, mut ref n, r);
            int address = emit.addressOf(mut ref n, emit.inCell(left));
            emit.callRuntime(ref p, mut ref n, "$append", [address, right], 6);
            return left;
        }
        int a = nativeRef(ref p, mut ref n, l);
        int b = nativeRef(ref p, mut ref n, r);
        if (o == "+") {
            int joined = emit.callRuntime(ref p, mut ref n, "$concat", [a, b], 7);
            return emit.fresh2(ref p, mut ref n, joined, 7);
        }
        if (how < 2) {
            int same = emit.callRuntime(ref p, mut ref n, "$equal", [a, b], 5);
            if (how == 0) { return same; }
            int t = emit.newTemp(mut ref n);
            emit.op(mut ref n, emit.Op.Not, t, same, -1, 0);
            return t;
        }
        int order = emit.callRuntime(ref p, mut ref n, "$compare", [a, b], 1);
        int t = emit.newTemp(mut ref n);
        int fixed = emit.constant(mut ref n, 0);
        emit.op(mut ref n, emit.Op.Compare, t, order, fixed, how);
        return t;
    }
    if (typing.kindOf(ref n.c.types, type) == "enum") {
        emit.Spot left = nativePlace(ref p, mut ref n, l);
        int a = emit.loadPart(mut ref n, ref left, 0, 4);
        emit.Spot right = nativePlace(ref p, mut ref n, r);
        int b = emit.loadPart(mut ref n, ref right, 0, 4);
        int t = emit.newTemp(mut ref n);
        emit.op(mut ref n, emit.Op.Compare, t, a, b, how);
        return t;
    }
    int a = nativeLeft(ref p, mut ref n, l, r);
    int b = nativeDirect(ref p, mut ref n, r);
    int t = emit.newTemp(mut ref n);
    atLine(ref p, mut ref n, e);
    if (how < 0) {
        arithmetic(mut ref n, ref o, t, a, b, nativeType(ref n, e));
    } else if (checker.valueType(ref n.c, l) == 3 || checker.valueType(ref n.c, r) == 3) {
        emit.op(mut ref n, emit.Op.RealCompare, t, a, b, how);
    } else {
        emit.op(mut ref n, emit.Op.Compare, t, a, b, how);
    }
    return t;
}

// ---- Calls to built-in functions ----

int nativeInner(ref emit.Native n, int type) { return n.c.types.rows[type].a; }

int lineConstant(ref syntax.Tree p, mut ref emit.Native n, int e) {
    atLine(ref p, mut ref n, e);
    return emit.constant(mut ref n, n.line);
}

int nativeListCall(ref syntax.Tree p, mut ref emit.Native n, int e, ref String f, ref List<int> args) {
    int type = nativeType(ref n, e);
    int item = nativeInner(ref n, nativeType(ref n, args[0]));
    int item_size = emit.sizeOf(ref p, ref n, item);
    int size = emit.constant(mut ref n, item_size);
    int list = nativeRef(ref p, mut ref n, args[0]);
    if (f == "sort") {
        int fixed = emit.constant(mut ref n, item);
        emit.callRuntime(ref p, mut ref n, "$sortList", [list, size, fixed], 6);
        return -1;
    }
    if (f == "removeLast") {
        int result = emit.cellFor(ref p, mut ref n, type);
        int none = emit.newLabel(mut ref n);
        int done = emit.newLabel(mut ref n);
        int length = emit.loadPart(mut ref n, emit.behind(list, 0), 8, 4);
        emit.op(mut ref n, emit.Op.JumpUnless, -1, length, -1, none);
        int last = emit.newTemp(mut ref n);
        int fixed = emit.constant(mut ref n, 1);
        emit.op(mut ref n, emit.Op.Subtract, last, length, fixed, 4);
        emit.storePart(mut ref n, emit.behind(list, 0), 8, 4, last);
        int start = emit.loadPart(mut ref n, emit.behind(list, 0), 0, 8);
        int from = emit.newTemp(mut ref n);
        emit.op(mut ref n, emit.Op.Item, from, last, start, item_size);
        int value = emit.load(ref p, mut ref n, emit.behind(from, 0), item);
        emit.makeInto(ref p, mut ref n, emit.inCell(result), type, 1, [value]);
        emit.jump(mut ref n, done);
        emit.label(mut ref n, none);
        emit.makeInto(ref p, mut ref n, emit.inCell(result), type, 0, []);
        emit.label(mut ref n, done);
        return emit.fresh2(ref p, mut ref n, result, type);
    }
    int x = nativeValue(ref p, mut ref n, args[1]);
    if (f == "add") {
        int to = emit.callRuntime(ref p, mut ref n, "$addPlace", [list, size], 2);
        emit.store(ref p, mut ref n, emit.behind(to, 0), item, x);
        emit.nativeTaken(mut ref n, x);
        return -1;
    }
    if (f == "removeAt") {
        int out = emit.cellFor(ref p, mut ref n, type);
        int address = emit.addressOf(mut ref n, emit.inCell(out));
        int line = lineConstant(ref p, mut ref n, e);
        emit.callRuntime(ref p, mut ref n, "$takeOut", [list, x, size, address, line], 6);
        return emit.fresh2(ref p, mut ref n, out, type);
    }
    int y = nativeValue(ref p, mut ref n, args[2]);
    int line = lineConstant(ref p, mut ref n, e);
    if (f == "swap") {
        emit.callRuntime(ref p, mut ref n, "$swap", [list, x, y, size, line], 6);
    } else {
        int to = emit.callRuntime(ref p, mut ref n, "$insertPlace", [list, x, size, line], 2);
        emit.store(ref p, mut ref n, emit.behind(to, 0), item, y);
        emit.nativeTaken(mut ref n, y);
    }
    return -1;
}

// The address of a key: of a String, or of a number that fills 8 bytes.
public int nativeKey(ref syntax.Tree p, mut ref emit.Native n, int e, int map) {
    if (nativeInner(ref n, map) == 7) { return nativeRef(ref p, mut ref n, e); }
    int value = nativeValue(ref p, mut ref n, e);
    return emit.addressOfValue(mut ref n, value, 2);
}

public int isTextMap(mut ref emit.Native n, int map) {
    if (nativeInner(ref n, map) == 7) { return emit.constant(mut ref n, 1); }
    return emit.constant(mut ref n, 0);
}

int nativeMapCall(ref syntax.Tree p, mut ref emit.Native n, int e, ref String f, ref List<int> args) {
    int type = nativeType(ref n, e);
    int map_type = nativeType(ref n, args[0]);
    int key_type = nativeInner(ref n, map_type);
    int value_type = n.c.types.rows[map_type].b;
    int size = emit.constant(mut ref n, emit.sizeOf(ref p, ref n, value_type));
    int text = isTextMap(mut ref n, map_type);
    int map = nativeRef(ref p, mut ref n, args[0]);
    if (f == "keys") {
        int list = emit.cellFor(ref p, mut ref n, type);
        int to = emit.addressOf(mut ref n, emit.inCell(list));
        int key_size = emit.constant(mut ref n, emit.sizeOf(ref p, ref n, key_type));
        emit.callRuntime(ref p, mut ref n, "$keys", [to, map, text, key_size], 6);
        return emit.fresh2(ref p, mut ref n, list, type);
    }
    if (f == "put") {
        int key = nativeValue(ref p, mut ref n, args[1]);
        mut int kept = 2;
        if (key_type == 7) { kept = 7; }
        int key_address = emit.addressOfValue(mut ref n, key, kept);
        int value = nativeValue(ref p, mut ref n, args[2]);
        int value_address = emit.addressOfValue(mut ref n, value, value_type);
        int drop = emit.dropAddress(ref p, mut ref n, value_type);
        emit.callRuntime(ref p, mut ref n, "$put", [map, key_address, text, value_address, size, drop], 6);
        emit.nativeTaken(mut ref n, value);
        emit.nativeTaken(mut ref n, key);
        return -1;
    }
    int key = nativeKey(ref p, mut ref n, args[1], map_type);
    if (f == "has") {
        int found = emit.callRuntime(ref p, mut ref n, "$mapFind", [map, key, text, size], 2);
        int t = emit.newTemp(mut ref n);
        int fixed = emit.constant(mut ref n, 0);
        emit.op(mut ref n, emit.Op.Compare, t, found, fixed, 1);
        return t;
    }
    int result = emit.cellFor(ref p, mut ref n, type);
    int none = emit.newLabel(mut ref n);
    int done = emit.newLabel(mut ref n);
    mut int value = -1;
    if (f == "remove") {
        value = emit.cellFor(ref p, mut ref n, value_type);
        int out = emit.addressOf(mut ref n, emit.inCell(value));
        int good = emit.callRuntime(ref p, mut ref n, "$remove", [map, key, text, out, size], 5);
        emit.op(mut ref n, emit.Op.JumpUnless, -1, good, -1, none);
    } else {
        int found = emit.callRuntime(ref p, mut ref n, "$mapFind", [map, key, text, size], 2);
        emit.op(mut ref n, emit.Op.JumpUnless, -1, found, -1, none);
        value = emit.copyValue(ref p, mut ref n, emit.behind(found, 0), value_type);
    }
    emit.makeInto(ref p, mut ref n, emit.inCell(result), type, 1, [value]);
    emit.jump(mut ref n, done);
    emit.label(mut ref n, none);
    emit.makeInto(ref p, mut ref n, emit.inCell(result), type, 0, []);
    emit.label(mut ref n, done);
    return emit.fresh2(ref p, mut ref n, result, type);
}

int nativeOptionCall(ref syntax.Tree p, mut ref emit.Native n, int e, ref String f, ref List<int> args) {
    int type = nativeType(ref n, e);
    int option_type = nativeType(ref n, args[0]);
    int option = nativeValue(ref p, mut ref n, args[0]);
    mut int other = -1;
    if (f == "orElse") {
        other = nativeValue(ref p, mut ref n, args[1]);
    } else {
        other = nativeRef(ref p, mut ref n, args[1]);
    }
    int line = lineConstant(ref p, mut ref n, e);
    int result = emit.cellFor(ref p, mut ref n, type);
    int none = emit.newLabel(mut ref n);
    int done = emit.newLabel(mut ref n);
    int tag = emit.loadPart(mut ref n, emit.inCell(option), 0, 4);
    emit.op(mut ref n, emit.Op.JumpUnless, -1, tag, -1, none);
    int value = emit.takeCase(ref p, mut ref n, option_type, 1, emit.inCell(option));
    if (f == "orFail") {
        emit.makeInto(ref p, mut ref n, emit.inCell(result), type, 0, [value]);
    } else {
        emit.store(ref p, mut ref n, emit.inCell(result), type, value);
    }
    if (f == "orElse" && emit.nativeHolds(ref p, mut ref n, type)) {
        emit.dropSpot(ref p, mut ref n, emit.inCell(other), type);
    }
    emit.jump(mut ref n, done);
    emit.label(mut ref n, none);
    if (f == "orElse") { emit.store(ref p, mut ref n, emit.inCell(result), type, other); }
    if (f == "orStop") { emit.callRuntime(ref p, mut ref n, "$stop", [other, line], 6); }
    if (f == "orFail") {
        int message = emit.copyValue(ref p, mut ref n, emit.behind(other, 0), 7);
        emit.makeInto(ref p, mut ref n, emit.inCell(result), type, 1, [message]);
    }
    emit.label(mut ref n, done);
    if (f == "orElse") { emit.nativeTaken(mut ref n, other); }
    return emit.fresh2(ref p, mut ref n, result, type);
}

// The operations that only the runtime can name.
int nativeRaw(ref syntax.Tree p, mut ref emit.Native n, int e, ref String f, ref List<int> args) {
    if (f == "$address") { return nativeRef(ref p, mut ref n, args[0]); }
    if (f == "$arm") {
        if (n.arm) { return emit.constant(mut ref n, 1); }
        return emit.constant(mut ref n, 0);
    }
    if (f == "$linux") {
        if (n.linux) { return emit.constant(mut ref n, 1); }
        return emit.constant(mut ref n, 0);
    }
    if (f == "$handler") {
        int unit = emit.runtimeUnit(mut ref n, "$timeUp");
        return emit.unitAddress(mut ref n, unit);
    }
    mut List<int> values = [];
    for (int a : args) {
        mut int value = nativeValue(ref p, mut ref n, a);
        if (value < 0 && values.length == 0 && (slice(ref f, 1, 3) == "lo" || slice(ref f, 1, 3) == "st")) {
            int t = emit.newTemp(mut ref n);             // an address must be in a cell
            emit.op(mut ref n, emit.Op.Set, t, value, -1, 0);
            value = t;
        }
        add(mut ref values, value);
    }
    if (f == "$bits" || f == "$real") { return values[0]; }
    int t = emit.newTemp(mut ref n);
    switch (ref f) {
        case "$load1" -> { emit.opMemory(mut ref n, emit.Op.Load, t, -1, 1, emit.noSpot(), emit.behind(values[0], 0)); }
        case "$load4" -> { emit.opMemory(mut ref n, emit.Op.Load, t, -1, 4, emit.noSpot(), emit.behind(values[0], 0)); }
        case "$load8" -> { emit.opMemory(mut ref n, emit.Op.Load, t, -1, 8, emit.noSpot(), emit.behind(values[0], 0)); }
        case "$store1" -> { emit.storePart(mut ref n, emit.behind(values[0], 0), 0, 1, values[1]); }
        case "$store4" -> { emit.storePart(mut ref n, emit.behind(values[0], 0), 0, 4, values[1]); }
        case "$store8" -> { emit.storePart(mut ref n, emit.behind(values[0], 0), 0, 8, values[1]); }
        case "$copy" -> { emit.op(mut ref n, emit.Op.CopyBytes, values[0], values[1], values[2], 0); }
        case "$fill" -> { emit.op(mut ref n, emit.Op.Fill, values[0], values[1], values[2], 0); }
        case "$mul" -> { emit.op(mut ref n, emit.Op.Wrap, t, values[0], values[1], 0); }
        case "$xor" -> { emit.op(mut ref n, emit.Op.Wrap, t, values[0], values[1], 1); }
        case "$and" -> { emit.op(mut ref n, emit.Op.Wrap, t, values[0], values[1], 2); }
        case "$shift" -> { emit.op(mut ref n, emit.Op.Wrap, t, values[0], values[1], 3); }
        case "$global" -> { emit.op(mut ref n, emit.Op.Global, t, -1, -1, n.constants[-1 - values[0]]); }
        default -> {
            mut emit.Op what = emit.Op.System;
            mut int address = -1;
            if (f == "$call") {
                what = emit.Op.CallAddress;
                address = removeAt(mut ref values, 0);
            }
            add(mut ref n.code, emit.Ins {
                op: what, d: t, a: address, b: -1, x: 0, to: emit.noSpot(), from: emit.noSpot(), line: 0,
                depth: n.depth, args: values
            });
        }
    }
    return t;
}

int nativeConvert(ref syntax.Tree p, mut ref emit.Native n, int e, int a) {
    int from = checker.valueType(ref n.c, a);
    int to = nativeType(ref n, e);
    int value = nativeValue(ref p, mut ref n, a);
    atLine(ref p, mut ref n, e);
    if (from == to || (from != 3 && (to == 2 || (to == 1 && from == 4)))) { return value; }
    int t = emit.newTemp(mut ref n);
    if (to == 3) {
        emit.op(mut ref n, emit.Op.ToReal, t, value, -1, 0);
    } else if (from == 3) {
        emit.op(mut ref n, emit.Op.ToWhole, t, value, -1, emit.widthOf(to));
    } else {
        emit.op(mut ref n, emit.Op.Fit, t, value, -1, emit.widthOf(to));
    }
    return t;
}

int nativeBuiltin(ref syntax.Tree p, mut ref emit.Native n, int e) {
    mut List<int> args = [];
    for (ref syntax.Item i : p.exprs[e].items) { add(mut ref args, i.value); }
    String f = copy(ref p.exprs[e].text);
    int type = nativeType(ref n, e);
    if (slice(ref f, 0, 1) == "$") { return nativeRaw(ref p, mut ref n, e, ref f, ref args); }
    if (f == "toInt" || f == "toLong" || f == "toDouble" || f == "toByte") {
        return nativeConvert(ref p, mut ref n, e, args[0]);
    }
    if (f == "copy") {
        if (!expressions.isStored(ref p, args[0])) { return nativeValue(ref p, mut ref n, args[0]); }
        emit.Spot from = nativePlace(ref p, mut ref n, args[0]);
        int value = emit.copyValue(ref p, mut ref n, ref from, type);
        return emit.fresh2(ref p, mut ref n, value, type);
    }
    if (f == "add" || f == "insert" || f == "removeLast" || f == "removeAt" || f == "swap" || f == "sort") {
        return nativeListCall(ref p, mut ref n, e, ref f, ref args);
    }
    if (f == "put" || f == "get" || f == "has" || f == "remove" || f == "keys") {
        return nativeMapCall(ref p, mut ref n, e, ref f, ref args);
    }
    if (f == "orElse" || f == "orStop" || f == "orFail") {
        return nativeOptionCall(ref p, mut ref n, e, ref f, ref args);
    }
    // The rest are functions of the runtime with nearly the same name.
    mut String name = "$" + f;
    if (f == "print" || f == "toString") {
        int given = nativeType(ref n, args[0]);
        mut String suffix = "Long";
        if (given == 3) { suffix = "Double"; }
        if (given == 5) { suffix = "Boolean"; }
        if (f == "toString") { name = "$from" + suffix; } else if (given != 7) { name = "$print" + suffix; }
    }
    int decl = orStop(get(ref n.c.functions, ref name), "the runtime has every built-in function");
    mut List<int> values = [];
    for (int i = 0; i < args.length; i++) {
        if (p.decls[decl].params[i].mark == "ref") {
            add(mut ref values, nativeRef(ref p, mut ref n, args[i]));
        } else {
            add(mut ref values, nativeValue(ref p, mut ref n, args[i]));
        }
    }
    if (p.decls[decl].params.length > values.length) { add(mut ref values, lineConstant(ref p, mut ref n, e)); }
    int result = emit.callRuntime(ref p, mut ref n, ref name, ref values, type);
    return emit.fresh2(ref p, mut ref n, result, type);
}

// Does the function check something about its call? Then it gets the line of the call as one more argument, to say
// who broke the requirement.
public boolean hasRequires(ref syntax.Tree p, int f) {
    for (ref syntax.Contract k : p.decls[f].contracts) {
        if (!k.ensures_) { return true; }
    }
    return false;
}

int nativeCall(ref syntax.Tree p, mut ref emit.Native n, int e) {
    int f = checker.calledFunction(ref p, ref n.c, e);
    if (f < 0) { return nativeBuiltin(ref p, mut ref n, e); }
    mut List<int> values = [];
    mut List<int> taken = [];
    mut int last_call = -1;                 // arguments from here on need no copy
    for (int k = 0; k < p.exprs[e].items.length; k++) {
        if (hasCall(ref p, p.exprs[e].items[k].value)) { last_call = k; }
    }
    for (int k = 0; k < p.decls[f].params.length; k++) {
        int value = p.exprs[e].items[k].value;
        if (p.decls[f].params[k].mark == "ref" || p.decls[f].params[k].mark == "mut ref") {
            add(mut ref values, nativeRef(ref p, mut ref n, value));
        } else if (typing.isCopied(n.c.types.written[p.decls[f].params[k].type])) {
            if (k >= last_call) {
                add(mut ref values, nativeDirect(ref p, mut ref n, value));
            } else {
                add(mut ref values, nativeValue(ref p, mut ref n, value));
            }
        } else {                            // the function gets the address, and owns what is there
            int given = nativeValue(ref p, mut ref n, value);
            add(mut ref taken, given);
            add(mut ref values, emit.addressOf(mut ref n, emit.inCell(given)));
        }
    }
    for (int cell : taken) { emit.nativeTaken(mut ref n, cell); }
    if (hasRequires(ref p, f)) { add(mut ref values, emit.constant(mut ref n, messages.codeLine(p.exprs[e].at))); }
    int unit = emit.unitFor(mut ref n, "function", f, 0);
    int type = nativeType(ref n, e);
    int result = emit.callUnit(ref p, mut ref n, unit, ref values, type);
    return emit.fresh2(ref p, mut ref n, result, type);
}

// ---- Other expressions ----

public void leaveNative(ref syntax.Tree p, mut ref emit.Native n) {
    emit.nativeDropFrom(ref p, mut ref n, n.body);
    emit.jump(mut ref n, n.leave);
}

int nativeTry(ref syntax.Tree p, mut ref emit.Native n, int e) {
    int left = p.exprs[e].left;
    int value = nativeValue(ref p, mut ref n, left);
    int from = nativeType(ref n, left);
    int to = n.c.types.written[p.decls[n.current].result];
    int good = emit.newLabel(mut ref n);
    int tag = emit.loadPart(mut ref n, emit.inCell(value), 0, 4);
    emit.op(mut ref n, emit.Op.JumpUnless, -1, tag, -1, good);
    int message = emit.takeCase(ref p, mut ref n, from, 1, emit.inCell(value));
    emit.Spot result = copy(ref n.result);
    emit.makeInto(ref p, mut ref n, ref result, to, 1, [message]);
    leaveNative(ref p, mut ref n);
    emit.label(mut ref n, good);
    if (nativeType(ref n, e) == 6) { return -1; }
    int out = emit.takeCase(ref p, mut ref n, from, 0, emit.inCell(value));
    return emit.fresh2(ref p, mut ref n, out, nativeType(ref n, e));
}

int nativeStored(ref syntax.Tree p, mut ref emit.Native n, int e) {
    int type = nativeType(ref n, e);
    emit.Spot from = nativePlace(ref p, mut ref n, e);
    int value = emit.load(ref p, mut ref n, ref from, type);
    if (emit.nativeHolds(ref p, mut ref n, type)) { emit.zero(ref p, mut ref n, ref from, type); }
    return emit.fresh2(ref p, mut ref n, value, type);
}

List<int> nativeItems(ref syntax.Tree p, mut ref emit.Native n, int e) {
    mut List<int> values = [];
    for (ref syntax.Item i : p.exprs[e].items) { add(mut ref values, nativeValue(ref p, mut ref n, i.value)); }
    for (int value : values) { emit.nativeTaken(mut ref n, value); }
    return values;
}

int nativeStruct(ref syntax.Tree p, mut ref emit.Native n, int e) {
    int type = nativeType(ref n, e);
    List<int> values = nativeItems(ref p, mut ref n, e);
    int block = emit.cellFor(ref p, mut ref n, type);
    if (values.length == 0) {
        emit.zero(ref p, mut ref n, emit.inCell(block), type);
        return emit.fresh2(ref p, mut ref n, block, type);
    }
    List<int> types = emit.fieldTypes(ref p, ref n, type);
    for (int i = 0; i < values.length; i++) {
        for (int k = 0; k < types.length; k++) {
            if (p.decls[n.c.types.rows[type].decl].params[k].name == p.exprs[e].items[i].name) {
                emit.Spot to = emit.moved(emit.inCell(block), emit.spaceOf(ref p, ref n, ref types, k, types[k]));
                emit.store(ref p, mut ref n, ref to, types[k], values[i]);
            }
        }
    }
    return emit.fresh2(ref p, mut ref n, block, type);
}

int nativeList(ref syntax.Tree p, mut ref emit.Native n, int e) {
    int type = nativeType(ref n, e);
    int item = nativeInner(ref n, type);
    int size = emit.sizeOf(ref p, ref n, item);
    List<int> values = nativeItems(ref p, mut ref n, e);
    int list = emit.cellFor(ref p, mut ref n, type);
    if (values.length == 0) {
        emit.zero(ref p, mut ref n, emit.inCell(list), type);
        return emit.fresh2(ref p, mut ref n, list, type);
    }
    int to = emit.addressOf(mut ref n, emit.inCell(list));
    int count = emit.constant(mut ref n, values.length);
    int fixed = emit.constant(mut ref n, size);
    emit.callRuntime(ref p, mut ref n, "$sizeList", [to, count, fixed], 6);
    int start = emit.loadPart(mut ref n, emit.inCell(list), 0, 8);
    for (int i = 0; i < values.length; i++) {
        emit.store(ref p, mut ref n, emit.behind(start, i * size), item, values[i]);
    }
    return emit.fresh2(ref p, mut ref n, list, type);
}

int nativeUnary(ref syntax.Tree p, mut ref emit.Native n, int e) {
    int type = nativeType(ref n, e);
    int x = nativeValue(ref p, mut ref n, p.exprs[e].left);
    int t = emit.newTemp(mut ref n);
    atLine(ref p, mut ref n, e);
    if (p.exprs[e].op == "!") {
        emit.op(mut ref n, emit.Op.Not, t, x, -1, 0);
    } else if (p.exprs[e].op == "~") {
        int all = emit.constant(mut ref n, -1);
        emit.op(mut ref n, emit.Op.Wrap, t, x, all, 1);
    } else if (type == 3) {
        emit.op(mut ref n, emit.Op.RealNegate, t, x, -1, 0);
    } else {
        int fixed = emit.constant(mut ref n, 0);
        emit.op(mut ref n, emit.Op.Subtract, t, fixed, x, emit.widthOf(type));
    }
    return t;
}

int nativeLiteral(ref syntax.Tree p, mut ref emit.Native n, int e) {
    int type = nativeType(ref n, e);
    if (type == 7) {
        int address = textAddress(mut ref n, ref p.exprs[e].text);
        return emit.load(ref p, mut ref n, emit.behind(address, 0), 7);
    }
    if (type == 5) {
        if (p.exprs[e].text == "true") { return emit.constant(mut ref n, 1); }
        return emit.constant(mut ref n, 0);
    }
    switch (parseDouble(lexer.withoutMarks(ref p.exprs[e].text))) {
        case Ok(x) -> { return emit.constant(mut ref n, realBits(x)); }
        case Fail(message) -> { stop("the checker accepted this number"); }
    }
}

public int wholeConstant(mut ref emit.Native n, ref String digits, int type) {
    if (type == 3) {
        switch (parseDouble(ref digits)) {
            case Ok(x) -> {
                if (x < 0) { return emit.constant(mut ref n, realBits(-x) - 9223372036854775807 - 1); }
                return emit.constant(mut ref n, realBits(x));
            }
            case Fail(message) -> { stop("the checker accepted this number"); }
        }
    }
    switch (parseLong(ref digits)) {
        case Ok(x) -> { return emit.constant(mut ref n, x); }
        case Fail(message) -> { stop("the checker accepted this number"); }
    }
}

int nativePlain(ref syntax.Tree p, mut ref emit.Native n, int e) {
    int type = nativeType(ref n, e);
    switch (typing.wholeLiteral(ref p, e)) {
        case Some(digits) -> { return wholeConstant(mut ref n, ref digits, type); }
        case None -> { }
    }
    switch (ref p.exprs[e].kind) {
        case "literal" -> { return nativeLiteral(ref p, mut ref n, e); }
        case "call" -> { return nativeCall(ref p, mut ref n, e); }
        case "struct" -> { return nativeStruct(ref p, mut ref n, e); }
        case "case" -> {
            int which = typing.findCase(ref p, ref n.c.types, type, ref p.exprs[e].text);
            List<int> values = nativeItems(ref p, mut ref n, e);
            int made = emit.makeCase(ref p, mut ref n, type, which, ref values);
            return emit.fresh2(ref p, mut ref n, made, type);
        }
        case "list" -> { return nativeList(ref p, mut ref n, e); }
        case "try" -> { return nativeTry(ref p, mut ref n, e); }
        case "unary" -> { return nativeUnary(ref p, mut ref n, e); }
        case "binary" -> { return nativeBinary(ref p, mut ref n, e); }
        default -> { return nativeStored(ref p, mut ref n, e); }
    }
}

// Works out a value. The result is a constant, a cell with a number, or a block that holds a larger value,
// which this statement owns until something takes it.
public int nativeValue(ref syntax.Tree p, mut ref emit.Native n, int e) {
    int value = nativePlain(ref p, mut ref n, e);
    if (n.c.expr_to[e] != 3 || nativeType(ref n, e) == 3) { return value; }
    int t = emit.newTemp(mut ref n);
    emit.op(mut ref n, emit.Op.ToReal, t, value, -1, 0);
    return t;
}
