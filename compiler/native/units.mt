// Native code, part 1: from statements and whole functions to simple operations.

import messages;
import lexer;
import syntax;
import typing;
import native/emit;
import native/evaluate;

// ---- Statements ----
// The frame shrinks again after each statement and block, so that their cells share the same memory.

void nativeBindings(ref syntax.Tree p, mut ref emit.Native n, ref List<syntax.Name> names, int type, int which,
                    ref emit.Spot base, boolean lent) {
    for (int k = 0; k < names.length; k++) {
        int value = typing.caseValue(ref p, ref n.c.types, type, which, k);
        emit.Spot from = emit.caseSpot(ref p, mut ref n, type, which, k, ref base);
        if (lent) {
            evaluate.addNativeVar(mut ref n, ref names[k].text, value, ref from);
        } else {
            int cell = emit.cellFor(ref p, mut ref n, value);
            if (typing.isCopied(value)) {
                int loaded = emit.load(ref p, mut ref n, ref from, value);
                emit.set(mut ref n, cell, loaded);
            } else {
                emit.opMemory(mut ref n, emit.Op.Copy, -1, -1, emit.sizeOf(ref p, ref n, value), emit.inCell(cell),
                              ref from);
            }
            if (emit.nativeHolds(ref p, mut ref n, value)) {
                emit.zero(ref p, mut ref n, ref from, value);
                emit.nativeOwn(ref p, mut ref n, emit.inCell(cell), value);
            }
            evaluate.addNativeVar(mut ref n, ref names[k].text, value, emit.inCell(cell));
        }
    }
}

void nativeSwitch(ref syntax.Tree p, mut ref emit.Native n, ref syntax.Stmt s) {
    int e = s.value;
    int type = evaluate.nativeType(ref n, e);
    int left = p.exprs[e].left;
    boolean lent = s.mark != "";
    boolean on_map = lent && p.exprs[e].kind == "index"
        && typing.kindOf(ref n.c.types, evaluate.nativeType(ref n, left)) == "Map";
    mut emit.Spot spot = emit.noSpot();
    mut int value = -1;                     // a number, or the tag of an enum
    if (on_map) {
        int map = evaluate.nativeType(ref n, left);
        int address = evaluate.nativeRef(ref p, mut ref n, left);
        int key = evaluate.nativeKey(ref p, mut ref n, p.exprs[e].right, map);
        int text = evaluate.isTextMap(mut ref n, map);
        int size = emit.constant(mut ref n, emit.sizeOf(ref p, ref n, n.c.types.rows[map].b));
        value = emit.callRuntime(ref p, mut ref n, "$mapFind", [address, key, text, size], 2);
        spot = emit.behind(value, 0);
    } else if (typing.isCopied(type)) {
        value = evaluate.nativeValue(ref p, mut ref n, e);
    } else if (lent) {
        spot = evaluate.nativePlace(ref p, mut ref n, e);
        if (type != 7) { value = emit.loadPart(mut ref n, ref spot, 0, 4); }
    } else {
        spot = emit.inCell(evaluate.nativeValue(ref p, mut ref n, e));
        if (type != 7) { value = emit.loadPart(mut ref n, ref spot, 0, 4); }
    }
    int vars = n.vars.length;
    int owned = n.owned.length;
    int done = emit.newLabel(mut ref n);
    for (ref syntax.Arm a : s.arms) {
        int next = emit.newLabel(mut ref n);
        int frame = n.frame;
        if (on_map) {
            if (a.text == "None") {
                emit.op(mut ref n, emit.Op.JumpIf, -1, value, -1, next);
            } else {
                emit.op(mut ref n, emit.Op.JumpUnless, -1, value, -1, next);
                if (a.names.length > 0) {
                    int item = typing.caseValue(ref p, ref n.c.types, type, 1, 0);
                    evaluate.addNativeVar(mut ref n, ref a.names[0].text, item, ref spot);
                }
            }
        } else if (a.kind == "case") {
            int which = typing.findCase(ref p, ref n.c.types, type, ref a.text);
            int fixed = emit.constant(mut ref n, which);
            emit.op(mut ref n, emit.Op.JumpCompare, 1, value, fixed, next);
            nativeBindings(ref p, mut ref n, ref a.names, type, which, ref spot, lent);
        } else if (a.kind != "default" && type == 7) {
            int x = emit.addressOf(mut ref n, ref spot);
            int y = evaluate.textAddress(mut ref n, ref a.text);
            int same = emit.callRuntime(ref p, mut ref n, "$equal", [x, y], 5);
            emit.op(mut ref n, emit.Op.JumpUnless, -1, same, -1, next);
        } else if (a.kind != "default" && type == 5) {
            if (a.text == "true") {
                int fixed = emit.constant(mut ref n, 1);
                emit.op(mut ref n, emit.Op.JumpCompare, 1, value, fixed, next);
            } else {
                int fixed = emit.constant(mut ref n, 0);
                emit.op(mut ref n, emit.Op.JumpCompare, 1, value, fixed, next);
            }
        } else if (a.kind != "default") {
            mut String digits = lexer.withoutMarks(ref a.text);
            if (a.negative) { digits = "-" + digits; }
            int wanted = evaluate.wholeConstant(mut ref n, ref digits, type);
            emit.op(mut ref n, emit.Op.JumpCompare, 1, value, wanted, next);
        }
        nativeBlock(ref p, mut ref n, ref a.body);
        emit.nativeRelease(ref p, mut ref n, owned);
        while (n.vars.length > vars) { removeLast(mut ref n.vars); }
        emit.jump(mut ref n, done);
        emit.label(mut ref n, next);
        n.frame = frame;
    }
    emit.label(mut ref n, done);
}

void nativeLoopBody(ref syntax.Tree p, mut ref emit.Native n, ref List<syntax.Stmt> body, int loop, int again,
                    int after) {
    int old_loop = n.loop;
    int old_again = n.again;
    int old_after = n.after;
    n.loop = loop;
    n.again = again;
    n.after = after;
    nativeBlock(ref p, mut ref n, ref body);
    n.loop = old_loop;
    n.again = old_again;
    n.after = old_after;
}

// The condition is at the end of the loop, so that each round has only one jump.
void nativeWhile(ref syntax.Tree p, mut ref emit.Native n, ref syntax.Stmt s) {
    int body = emit.newLabel(mut ref n);
    int again = emit.newLabel(mut ref n);
    int after = emit.newLabel(mut ref n);
    emit.jump(mut ref n, again);
    n.depth += 1;
    emit.label(mut ref n, body);
    nativeLoopBody(ref p, mut ref n, ref s.body, n.owned.length, again, after);
    emit.label(mut ref n, again);
    evaluate.nativeJump(ref p, mut ref n, s.value, true, body);
    n.depth -= 1;
    emit.label(mut ref n, after);
}

void nativeCount(ref syntax.Tree p, mut ref emit.Native n, ref syntax.Stmt s) {
    int type = n.c.types.written[s.type];
    int vars = n.vars.length;
    int counter = emit.cellFor(ref p, mut ref n, type);
    int owned = n.owned.length;
    int start = evaluate.nativeValue(ref p, mut ref n, s.value);
    emit.set(mut ref n, counter, start);
    emit.nativeRelease(ref p, mut ref n, owned);
    evaluate.addNativeVar(mut ref n, ref s.name, type, emit.inCell(counter));
    int body = emit.newLabel(mut ref n);
    int again = emit.newLabel(mut ref n);
    int test = emit.newLabel(mut ref n);
    int after = emit.newLabel(mut ref n);
    emit.jump(mut ref n, test);
    n.depth += 1;
    emit.label(mut ref n, body);
    nativeLoopBody(ref p, mut ref n, ref s.body, owned, again, after);
    emit.label(mut ref n, again);
    mut int step = emit.constant(mut ref n, 1);
    if (s.step >= 0) { step = evaluate.nativeDirect(ref p, mut ref n, s.step); }
    if (!n.quiet) { n.line = messages.codeLine(s.at); }
    evaluate.arithmetic(mut ref n, ref s.op, counter, counter, step, type);
    emit.nativeRelease(ref p, mut ref n, owned);
    emit.label(mut ref n, test);
    evaluate.nativeJump(ref p, mut ref n, s.condition, true, body);
    n.depth -= 1;
    emit.label(mut ref n, after);
    while (n.vars.length > vars) { removeLast(mut ref n.vars); }
}

void nativeEach(ref syntax.Tree p, mut ref emit.Native n, ref syntax.Stmt s) {
    int item = n.c.types.written[s.type];
    int vars = n.vars.length;
    int owned = n.owned.length;
    mut emit.Spot list = emit.noSpot();
    if (s.mark != "" || (typing.isCopied(item) && s.op != "take")) {
        list = evaluate.nativePlace(ref p, mut ref n, s.value);
    } else {                                // a value of its own, which nothing else changes
        list = emit.inCell(evaluate.nativeValue(ref p, mut ref n, s.value));
    }
    int i = emit.newCell(mut ref n, 8, 8, false);
    int fixed = emit.constant(mut ref n, 0);
    emit.op(mut ref n, emit.Op.Set, i, fixed, -1, 0);
    int body = emit.newLabel(mut ref n);
    int again = emit.newLabel(mut ref n);
    int test = emit.newLabel(mut ref n);
    int after = emit.newLabel(mut ref n);
    emit.jump(mut ref n, test);
    n.depth += 1;
    emit.label(mut ref n, body);
    int loop = n.owned.length;
    int start = emit.loadPart(mut ref n, ref list, 0, 8);
    int address = emit.newTemp(mut ref n);
    emit.op(mut ref n, emit.Op.Item, address, i, start, emit.sizeOf(ref p, ref n, item));
    emit.Spot from = emit.behind(address, 0);
    if (s.mark != "") {
        evaluate.addNativeVar(mut ref n, ref s.name, item, ref from);
    } else {
        int cell = emit.cellFor(ref p, mut ref n, item);
        if (typing.isCopied(item)) {
            int loaded = emit.load(ref p, mut ref n, ref from, item);
            emit.set(mut ref n, cell, loaded);
        } else {
            emit.opMemory(mut ref n, emit.Op.Copy, -1, -1, emit.sizeOf(ref p, ref n, item), emit.inCell(cell),
                          ref from);
        }
        if (emit.nativeHolds(ref p, mut ref n, item)) {
            emit.zero(ref p, mut ref n, ref from, item);
            emit.nativeOwn(ref p, mut ref n, emit.inCell(cell), item);
        }
        evaluate.addNativeVar(mut ref n, ref s.name, item, emit.inCell(cell));
    }
    nativeLoopBody(ref p, mut ref n, ref s.body, loop, again, after);
    emit.nativeRelease(ref p, mut ref n, loop);
    emit.label(mut ref n, again);
    int count_one = emit.constant(mut ref n, 1);
    emit.op(mut ref n, emit.Op.Add, i, i, count_one, 8);
    emit.label(mut ref n, test);
    int length = emit.loadPart(mut ref n, ref list, 8, 4);
    emit.op(mut ref n, emit.Op.JumpCompare, 2, i, length, body);
    n.depth -= 1;
    emit.label(mut ref n, after);
    while (n.vars.length > vars) { removeLast(mut ref n.vars); }
    emit.nativeRelease(ref p, mut ref n, owned);
}

void nativeDeclare(ref syntax.Tree p, mut ref emit.Native n, ref syntax.Stmt s) {
    int owned = n.owned.length;
    int type = n.c.types.written[s.type];
    int cell = emit.cellFor(ref p, mut ref n, type);
    int frame = n.frame;
    int value = evaluate.nativeValue(ref p, mut ref n, s.value);
    emit.store(ref p, mut ref n, emit.inCell(cell), type, value);
    emit.nativeTaken(mut ref n, value);
    emit.nativeRelease(ref p, mut ref n, owned);
    n.frame = frame;
    emit.nativeOwn(ref p, mut ref n, emit.inCell(cell), type);
    evaluate.addNativeVar(mut ref n, ref s.name, type, emit.inCell(cell));
}

void nativeAssign(ref syntax.Tree p, mut ref emit.Native n, ref syntax.Stmt s) {
    emit.Spot to = evaluate.nativePlace(ref p, mut ref n, s.target);
    int type = evaluate.nativeType(ref n, s.target);
    if (s.op == "=") {
        int value = evaluate.nativeValue(ref p, mut ref n, s.value);
        if (emit.nativeHolds(ref p, mut ref n, type)) { emit.dropSpot(ref p, mut ref n, ref to, type); }
        emit.store(ref p, mut ref n, ref to, type, value);
        emit.nativeTaken(mut ref n, value);
        return;
    }
    if (type == 7) {
        int more = evaluate.nativeRef(ref p, mut ref n, s.value);
        int address = emit.addressOf(mut ref n, ref to);
        emit.callRuntime(ref p, mut ref n, "$append", [address, more], 6);
        return;
    }
    int value = evaluate.nativeDirect(ref p, mut ref n, s.value);
    if (!n.quiet) { n.line = messages.codeLine(s.at); }
    if (!to.pointer && n.cells[to.cell].width > 0) {
        evaluate.arithmetic(mut ref n, ref s.op, to.cell, to.cell, value, type);
        return;
    }
    int old = emit.load(ref p, mut ref n, ref to, type);
    int t = emit.newTemp(mut ref n);
    evaluate.arithmetic(mut ref n, ref s.op, t, old, value, type);
    emit.store(ref p, mut ref n, ref to, type, t);
}

void nativeIf(ref syntax.Tree p, mut ref emit.Native n, ref syntax.Stmt s) {
    int done = emit.newLabel(mut ref n);
    for (ref syntax.Arm a : s.arms) {
        int next = emit.newLabel(mut ref n);
        int frame = n.frame;
        if (a.kind == "if") { evaluate.nativeJump(ref p, mut ref n, a.condition, false, next); }
        n.frame = frame;
        nativeBlock(ref p, mut ref n, ref a.body);
        if (a.kind == "if") { emit.jump(mut ref n, done); }
        emit.label(mut ref n, next);
    }
    emit.label(mut ref n, done);
}

void nativeStatement(ref syntax.Tree p, mut ref emit.Native n, ref syntax.Stmt s) {
    if (s.kind == "declare") {
        nativeDeclare(ref p, mut ref n, ref s);
        return;
    }
    int owned = n.owned.length;
    int frame = n.frame;
    switch (ref s.kind) {
        case "assign" -> { nativeAssign(ref p, mut ref n, ref s); }
        case "expr" -> { evaluate.nativeValue(ref p, mut ref n, s.value); }
        case "if" -> { nativeIf(ref p, mut ref n, ref s); }
        case "while" -> { nativeWhile(ref p, mut ref n, ref s); }
        case "count" -> { nativeCount(ref p, mut ref n, ref s); }
        case "each" -> { nativeEach(ref p, mut ref n, ref s); }
        case "switch" -> { nativeSwitch(ref p, mut ref n, ref s); }
        case "break" -> {
            emit.nativeDropFrom(ref p, mut ref n, n.loop);
            emit.jump(mut ref n, n.after);
        }
        case "continue" -> {
            emit.nativeDropFrom(ref p, mut ref n, n.loop);
            emit.jump(mut ref n, n.again);
        }
        default -> {
            if (s.value >= 0) {
                int value = evaluate.nativeValue(ref p, mut ref n, s.value);
                emit.Spot result = copy(ref n.result);
                emit.store(ref p, mut ref n, ref result, evaluate.nativeType(ref n, s.value), value);
                emit.nativeTaken(mut ref n, value);
            }
            evaluate.leaveNative(ref p, mut ref n);
            while (n.owned.length > owned) { removeLast(mut ref n.owned); }
        }
    }
    emit.nativeRelease(ref p, mut ref n, owned);
    n.frame = frame;
}

void nativeBlock(ref syntax.Tree p, mut ref emit.Native n, ref List<syntax.Stmt> block) {
    int vars = n.vars.length;
    int owned = n.owned.length;
    int frame = n.frame;
    for (ref syntax.Stmt s : block) { nativeStatement(ref p, mut ref n, ref s); }
    emit.nativeRelease(ref p, mut ref n, owned);
    while (n.vars.length > vars) { removeLast(mut ref n.vars); }
    n.frame = frame;
}

// ---- Units ----

// `caller` is the cell with the line of the call, for a `requires`.
void nativeContract(ref syntax.Tree p, mut ref emit.Native n, ref syntax.Contract k, int caller) {
    int vars = n.vars.length;
    int frame = n.frame;
    int result = n.c.types.written[p.decls[n.current].result];
    int done = emit.newLabel(mut ref n);
    emit.Spot spot = copy(ref n.result);
    if (k.ensures_ && result != 6) { evaluate.addNativeVar(mut ref n, "result", result, ref spot); }
    if (k.only_case != "") {
        int which = typing.findCase(ref p, ref n.c.types, result, ref k.only_case);
        int tag = emit.loadPart(mut ref n, ref spot, 0, 4);
        int fixed = emit.constant(mut ref n, which);
        emit.op(mut ref n, emit.Op.JumpCompare, 1, tag, fixed, done);
        nativeBindings(ref p, mut ref n, ref k.names, result, which, ref spot, true);
    }
    evaluate.nativeJump(ref p, mut ref n, k.value, true, done);
    int line = emit.constant(mut ref n, messages.codeLine(k.at));
    if (k.ensures_) {
        emit.callRuntime(ref p, mut ref n, "$brokenEnsures", [line], 6);
    } else {
        emit.callRuntime(ref p, mut ref n, "$brokenCall", [caller, line], 6);
    }
    emit.label(mut ref n, done);
    while (n.vars.length > vars) { removeLast(mut ref n.vars); }
    n.frame = frame;
}

// Parameter `k` lies above the frame, where the caller put it.
int parameter(mut ref emit.Native n, int k, int width) {
    add(mut ref n.cells, emit.Cell { width: width, size: 8, offset: 16 + 8 * k, addressed: false, temporary: false });
    return n.cells.length - 1;
}

void nativeFunction(ref syntax.Tree p, mut ref emit.Native n, int f) {
    n.current = f;
    n.quiet = slice(ref p.decls[f].name, 0, 1) == "$";
    if (!n.quiet) { n.line = messages.codeLine(p.decls[f].at); }
    int type = n.c.types.written[p.decls[f].result];
    mut int first = 0;
    if (typing.isCopied(type)) {
        int cell = emit.cellFor(ref p, mut ref n, type);
        n.result = emit.inCell(cell);
        int fixed = emit.constant(mut ref n, 0);
        emit.op(mut ref n, emit.Op.Set, cell, fixed, -1, 0);
    } else if (type != 6) {
        first = 1;
        n.result = emit.behind(parameter(mut ref n, 0, 8), 0);
        emit.Spot result = copy(ref n.result);
        emit.zero(ref p, mut ref n, ref result, type);
    }
    for (int k = 0; k < p.decls[f].params.length; k++) {
        String mark = copy(ref p.decls[f].params[k].mark);
        boolean lent = mark == "ref" || mark == "mut ref";
        int given = n.c.types.written[p.decls[f].params[k].type];
        mut emit.Spot spot = emit.noSpot();
        if (typing.isCopied(given) && !lent) {
            spot = emit.inCell(parameter(mut ref n, first + k, emit.widthOf(given)));
        } else {
            spot = emit.behind(parameter(mut ref n, first + k, 8), 0);
            if (!lent) { emit.nativeOwn(ref p, mut ref n, ref spot, given); }
        }
        evaluate.addNativeVar(mut ref n, ref p.decls[f].params[k].name, given, ref spot);
    }
    n.body = n.owned.length;
    mut int caller = -1;
    if (evaluate.hasRequires(ref p, f)) { caller = parameter(mut ref n, first + p.decls[f].params.length, 4); }
    for (ref syntax.Contract k : p.decls[f].contracts) {
        if (!k.ensures_) { nativeContract(ref p, mut ref n, ref k, caller); }
    }
    n.leave = emit.newLabel(mut ref n);
    nativeBlock(ref p, mut ref n, ref p.decls[f].body);
    emit.label(mut ref n, n.leave);
    for (ref syntax.Contract k : p.decls[f].contracts) {
        if (k.ensures_) { nativeContract(ref p, mut ref n, ref k, -1); }
    }
    emit.nativeRelease(ref p, mut ref n, 0);
    if (typing.isCopied(type)) {
        emit.op(mut ref n, emit.Op.Return, -1, n.result.cell, -1, 0);
    } else {
        emit.op(mut ref n, emit.Op.Return, -1, -1, -1, 0);
    }
}

// Frees everything that a value owns. The argument is its address.
void nativeDropType(ref syntax.Tree p, mut ref emit.Native n, int type) {
    int x = parameter(mut ref n, 0, 8);
    emit.Spot value = emit.behind(x, 0);
    String kind = typing.kindOf(ref n.c.types, type);
    if (kind == "List" || kind == "Map") {
        mut int inside_type = n.c.types.rows[type].a;
        if (kind == "Map") { inside_type = n.c.types.rows[type].b; }
        int size = emit.constant(mut ref n, emit.sizeOf(ref p, ref n, inside_type));
        int drop = emit.dropAddress(ref p, mut ref n, inside_type);
        if (kind == "List") {
            emit.callRuntime(ref p, mut ref n, "$dropList", [x, size, drop], 6);
        } else {
            int text = evaluate.isTextMap(mut ref n, type);
            emit.callRuntime(ref p, mut ref n, "$dropMap", [x, text, size, drop], 6);
        }
    }
    if (kind == "struct") {
        List<int> types = emit.fieldTypes(ref p, ref n, type);
        dropFields(ref p, mut ref n, ref types, ref value);
    }
    for (int i = 0; i < typing.caseCount(ref p, ref n.c.types, type); i++) {
        List<int> types = emit.caseTypes(ref p, ref n, type, i);
        if (types.length == 0) { continue; }
        int next = emit.newLabel(mut ref n);
        int tag = emit.loadPart(mut ref n, ref value, 0, 4);
        int fixed = emit.constant(mut ref n, i);
        emit.op(mut ref n, emit.Op.JumpCompare, 1, tag, fixed, next);
        if (emit.nativeBoxed(ref p, mut ref n, type)) {
            int block = emit.loadPart(mut ref n, ref value, 8, 8);
            int size = emit.constant(mut ref n, emit.blockSize(ref p, ref n, type, i));
            int unit = emit.unitFor(mut ref n, "block", type, i);
            int drop = emit.unitAddress(mut ref n, unit);
            int single = emit.constant(mut ref n, 1);
            emit.callRuntime(ref p, mut ref n, "$dropBlock", [block, single, size, size, drop], 6);
        } else {
            dropFields(ref p, mut ref n, ref types, emit.moved(ref value, 8));
        }
        emit.label(mut ref n, next);
    }
}

void dropFields(ref syntax.Tree p, mut ref emit.Native n, ref List<int> types, ref emit.Spot base) {
    for (int k = 0; k < types.length; k++) {
        if (emit.nativeHolds(ref p, mut ref n, types[k])) {
            emit.Spot field = emit.moved(ref base, emit.spaceOf(ref p, ref n, ref types, k, types[k]));
            emit.dropSpot(ref p, mut ref n, ref field, types[k]);
        }
    }
}

void copyFields(ref syntax.Tree p, mut ref emit.Native n, ref List<int> types, ref emit.Spot to, ref emit.Spot from) {
    for (int k = 0; k < types.length; k++) {
        int offset = emit.spaceOf(ref p, ref n, ref types, k, types[k]);
        emit.copyInto(ref p, mut ref n, emit.moved(ref to, offset), emit.moved(ref from, offset), types[k]);
    }
}

// Makes a separate copy of a value. The arguments are the addresses of the copy and of the value.
void nativeCopyType(ref syntax.Tree p, mut ref emit.Native n, int type) {
    int to_cell = parameter(mut ref n, 0, 8);
    int from_cell = parameter(mut ref n, 1, 8);
    emit.Spot to = emit.behind(to_cell, 0);
    emit.Spot from = emit.behind(from_cell, 0);
    String kind = typing.kindOf(ref n.c.types, type);
    if (kind == "List" || kind == "Map") {
        mut int inside_type = n.c.types.rows[type].a;
        if (kind == "Map") { inside_type = n.c.types.rows[type].b; }
        int size = emit.constant(mut ref n, emit.sizeOf(ref p, ref n, inside_type));
        int each = emit.copyAddress(ref p, mut ref n, inside_type);
        if (kind == "List") {
            emit.callRuntime(ref p, mut ref n, "$copyList", [to_cell, from_cell, size, each], 6);
        } else {
            int text = evaluate.isTextMap(mut ref n, type);
            emit.callRuntime(ref p, mut ref n, "$copyMap", [to_cell, from_cell, text, size, each], 6);
        }
    }
    if (kind == "struct") {
        List<int> types = emit.fieldTypes(ref p, ref n, type);
        copyFields(ref p, mut ref n, ref types, ref to, ref from);
    }
    int cases = typing.caseCount(ref p, ref n.c.types, type);
    if (cases == 0) { return; }
    emit.zero(ref p, mut ref n, ref to, type);
    int which = emit.loadPart(mut ref n, ref from, 0, 4);
    emit.storePart(mut ref n, ref to, 0, 4, which);
    for (int i = 0; i < cases; i++) {
        List<int> types = emit.caseTypes(ref p, ref n, type, i);
        if (types.length == 0) { continue; }
        int next = emit.newLabel(mut ref n);
        int tag = emit.loadPart(mut ref n, ref from, 0, 4);
        int fixed = emit.constant(mut ref n, i);
        emit.op(mut ref n, emit.Op.JumpCompare, 1, tag, fixed, next);
        if (emit.nativeBoxed(ref p, mut ref n, type)) {
            int size = emit.constant(mut ref n, emit.blockSize(ref p, ref n, type, i));
            int mine = emit.callRuntime(ref p, mut ref n, "$allocate", [size], 2);
            emit.storePart(mut ref n, ref to, 8, 8, mine);
            int block = emit.loadPart(mut ref n, ref from, 8, 8);
            copyFields(ref p, mut ref n, ref types, emit.behind(mine, 0), emit.behind(block, 0));
        } else {
            copyFields(ref p, mut ref n, ref types, emit.moved(ref to, 8), emit.moved(ref from, 8));
        }
        emit.label(mut ref n, next);
    }
}

// The first unit: runs `main` and then ends the program.
void nativeStart(ref syntax.Tree p, mut ref emit.Native n) {
    int main = orStop(get(ref n.c.functions, "main"), "the checker found `main`");
    int type = n.c.types.written[p.decls[main].result];
    if (p.paths.length > 1) {               // for the messages of the runtime: one name on each line
        int files = evaluate.textAddress(mut ref n, "\"" + join(ref p.paths, "\\n") + "\"");
        emit.callRuntime(ref p, mut ref n, "$setFiles", [files], 6);
    }
    int unit = emit.unitFor(mut ref n, "function", main, 0);
    mut List<int> values = [];
    if (evaluate.hasRequires(ref p, main)) {        // nothing in the program calls it, so its own line has to do
        add(mut ref values, emit.constant(mut ref n, messages.codeLine(p.decls[main].at)));
    }
    int result = emit.callUnit(ref p, mut ref n, unit, ref values, type);
    if (type != 6) {
        int good = emit.newLabel(mut ref n);
        int tag = emit.loadPart(mut ref n, emit.inCell(result), 0, 4);
        emit.op(mut ref n, emit.Op.JumpUnless, -1, tag, -1, good);
        emit.Spot place = emit.caseSpot(ref p, mut ref n, type, 1, 0, emit.inCell(result));
        int message = emit.addressOf(mut ref n, ref place);
        emit.callRuntime(ref p, mut ref n, "$failed", [message], 6);
        emit.label(mut ref n, good);
    }
    emit.callRuntime(ref p, mut ref n, "$finish", [], 6);
    emit.op(mut ref n, emit.Op.Return, -1, -1, -1, 0);
}

public void nativeUnit(ref syntax.Tree p, mut ref emit.Native n, int unit) {
    n.vars = [];
    n.owned = [];
    n.cells = [];
    n.constants = [];
    n.code = [];
    n.frame = 0;
    n.most = 0;
    n.labels = 0;
    n.depth = 0;
    n.line = 0;
    n.quiet = true;
    n.result = emit.noSpot();
    int id = n.units[unit].id;
    int which = n.units[unit].which;
    switch (copy(ref n.units[unit].kind)) {
        case "function" -> { nativeFunction(ref p, mut ref n, id); }
        case "drop" -> { nativeDropType(ref p, mut ref n, id); }
        case "copy" -> {
            n.quiet = false;                // copying deep data calls deeply
            nativeCopyType(ref p, mut ref n, id);
        }
        case "block" -> {
            List<int> types = emit.caseTypes(ref p, ref n, id, which);
            emit.Spot block = emit.behind(parameter(mut ref n, 0, 8), 0);
            dropFields(ref p, mut ref n, ref types, ref block);
        }
        default -> { nativeStart(ref p, mut ref n); }
    }
    if (n.code.length == 0 || n.code[n.code.length - 1].op != emit.Op.Return) {
        emit.op(mut ref n, emit.Op.Return, -1, -1, -1, 0);
    }
}
