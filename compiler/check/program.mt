// Checks statements, declarations and then the whole program.

import messages;
import lexer;
import syntax;
import parser;
import typing;
import check/checker;
import check/expressions;

// ---- Statements ----

void checkAssign(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Stmt s) {
    int target = s.target;
    mut int type = expressions.checkPlace(ref p, mut ref c, target, true);
    if (p.exprs[target].kind == "index" && typing.kindOf(ref c.types, c.expr_type[p.exprs[target].left]) == "Map") {
        messages.report(mut ref c.errors, p.exprs[target].at, "map-index", "A value is not stored in a map like this.",
                        "Write `put(mut ref map, key, value);`.", "");
        type = 0;
    }
    if (type == 0) {
        expressions.checkValue(ref p, mut ref c, s.value, 0);
        return;
    }
    int loans = c.loans.length;
    mut boolean indexed = false;
    mut int e = target;
    while (p.exprs[e].kind != "name") {
        if (p.exprs[e].kind == "index") { indexed = true; }
        e = p.exprs[e].left;
    }
    // The new value may still read the target, but must not move or change what holds it.
    if (indexed || s.op != "=") { checker.lend(ref p, mut ref c, target, "argument", 0); }
    if (s.op == "+=" && type == 7) {
        expressions.look(ref p, mut ref c, s.value, 7);
    } else if (s.op == "=") {
        expressions.checkValue(ref p, mut ref c, s.value, type);
    } else if (expressions.isBitwise(ref s.op) && type == 3) {
        expressions.checkValue(ref p, mut ref c, s.value, 0);
        messages.reportTypes(mut ref c.errors, p.exprs[target].at, "wrong-operands",
                             "This operator does not work on this value.", "Only whole numbers have bits to work with.", "", "double");
    } else if (expressions.isShift(ref s.op) && typing.isNumber(type)) {
        expressions.checkPlaces(ref p, mut ref c, s.value, type);
    } else if (typing.isNumber(type)) {
        expressions.checkValue(ref p, mut ref c, s.value, type);
    } else {
        expressions.checkValue(ref p, mut ref c, s.value, 0);
        messages.reportTypes(mut ref c.errors, p.exprs[target].at, "wrong-operands",
                             "This operator does not work on this value.", "", "a number",
                             typing.typeName(ref p, ref c.types, type));
    }
    checker.endLoans(mut ref c, loans);
    if (s.op == "=" && p.exprs[target].kind == "name") {        // a variable that was moved gets a new value
        int v = checker.findVar(ref c, ref p.exprs[target].text);
        c.vars[v].moved = 0;
    }
    checker.use(ref p, mut ref c, target, "change", 0);
}

void checkBindings(ref syntax.Tree p, mut ref checker.Checker c, ref List<syntax.Name> names, long at, ref String text,
                   int type, int which, ref String mark) {
    int size = typing.caseSize(ref p, ref c.types, type, which);
    for (int n = 0; n < names.length; n++) {
        mut int value = 0;
        if (n < size) { value = typing.caseValue(ref p, ref c.types, type, which, n); }
        checker.declare(mut ref c, ref names[n].text, names[n].at, value, mark == "mut ref", mark != "");
    }
    if (names.length != size) {
        messages.report(mut ref c.errors, at, "wrong-value-count", "This case carries another number of values.",
                        "Give each value a name.", ref text);
    }
}

void repeatedCase(mut ref checker.Checker c, ref syntax.Arm a, long old) {
    messages.reportRelated(mut ref c.errors, a.at, "repeated-case", "This case was already handled.", "Remove it.",
                           ref a.text, old);
}

void checkEnumArms(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Stmt s, int type) {
    String name = typing.typeName(ref p, ref c.types, type);
    mut boolean good = true;
    for (int i = 0; i < s.arms.length; i++) {
        if (s.arms[i].kind != "case") {
            good = false;
            messages.reportTypes(mut ref c.errors, s.arms[i].at, "bad-pattern",
                                 "A `switch` on an enum lists its cases.", "", ref name, ref s.arms[i].text);
            continue;
        }
        if (typing.findCase(ref p, ref c.types, type, ref s.arms[i].text) < 0) {
            messages.reportTypes(mut ref c.errors, s.arms[i].at, "unknown-case",
                                 "This enum has no case with this name.", "", ref name, ref s.arms[i].text);
            expressions.suggestCase(ref p, mut ref c, s.arms[i].at, type, ref s.arms[i].text);
        }
        for (int j = 0; j < i; j++) {
            if (s.arms[j].text == s.arms[i].text) { repeatedCase(mut ref c, ref s.arms[i], s.arms[j].at); }
        }
    }
    if (!good) { return; }
    for (int i = 0; i < typing.caseCount(ref p, ref c.types, type); i++) {
        String wanted = typing.caseName(ref p, ref c.types, type, i);
        mut boolean listed = false;
        for (ref syntax.Arm a : s.arms) {
            if (a.text == wanted) { listed = true; }
        }
        if (!listed) {
            messages.report(mut ref c.errors, s.at, "missing-case", "Every case of an enum must be listed.",
                            "Add this case.", ref wanted);
            return;
        }
    }
}

void checkLiteralArms(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Stmt s, int type) {
    for (int i = 0; i < s.arms.length; i++) {
        if (s.arms[i].kind == "default") { continue; }
        String text = copy(ref s.arms[i].text);
        String first = slice(ref text, 0, 1);
        boolean negative = s.arms[i].negative;
        mut String value = copy(ref text);
        if (negative) { value = "-" + text; }
        mut boolean good = false;
        if (s.arms[i].kind == "literal") {
            if (type == 7) {
                good = first == "\"" && !negative;
            } else if (type == 5) {
                good = (first == "t" || first == "f") && !negative;
            } else if (lexer.isDigit(ref first)) {
                good = typing.literalFits(lexer.withoutMarks(ref value), type);
            }
        }
        if (!good) {
            messages.reportTypes(mut ref c.errors, s.arms[i].at, "bad-pattern",
                                 "This `case` can never match the value.", "",
                                 typing.typeName(ref p, ref c.types, type), ref value);
        }
        for (int j = 0; j < i; j++) {
            if (s.arms[j].kind == "literal" && s.arms[j].negative == negative && s.arms[j].text == text) {
                repeatedCase(mut ref c, ref s.arms[i], s.arms[j].at);
            }
        }
    }
}

void checkSwitch(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Stmt s) {
    int e = s.value;
    long at = p.exprs[e].at;
    mut int held = e;               // the place that is lent: for `map[key]`, the map
    mut boolean on_map = false;
    mut int type = 0;
    if (s.mark != "" && !parser.isPlace(ref p, e)) {
        messages.report(mut ref c.errors, at, "ref-not-needed",
                        "This value has no name yet, so there is nothing to lend.", "Remove the mark.", "");
        type = expressions.checkValue(ref p, mut ref c, e, 0);
    } else if (s.mark != "") {
        type = expressions.checkPlace(ref p, mut ref c, e, true);
        on_map = p.exprs[e].kind == "index" && typing.kindOf(ref c.types, c.expr_type[p.exprs[e].left]) == "Map";
        if (on_map) { held = p.exprs[e].left; }
        if (type > 0) {
            if (s.mark == "ref") {
                checker.use(ref p, mut ref c, held, "lend", 0);
            } else {
                checker.use(ref p, mut ref c, held, "lend to change", 0);
            }
        }
        if (typing.isCopied(type)) {
            messages.report(mut ref c.errors, at, "ref-not-needed", "Numbers and booleans are read without a mark.",
                            "Remove the mark.", "");
        }
    } else {
        type = expressions.checkValue(ref p, mut ref c, e, 0);
    }
    boolean cases = typing.caseCount(ref p, ref c.types, type) > 0;
    if (cases) {
        checkEnumArms(ref p, mut ref c, ref s, type);
    } else if (type == 7 || type == 5 || (typing.isNumber(type) && type != 3)) {
        checkLiteralArms(ref p, mut ref c, ref s, type);
    } else if (type > 0) {
        messages.reportTypes(mut ref c.errors, at, "bad-switch", "A `switch` does not work on values of this type.",
                             "Use `if` and `else`.", "", typing.typeName(ref p, ref c.types, type));
    }

    checker.State before = checker.save(ref c);
    mut checker.State after = checker.unreached(ref c);
    int loans = c.loans.length;
    int vars = c.vars.length;
    for (ref syntax.Arm a : s.arms) {
        checker.restore(mut ref c, ref before);
        mut int which = -1;
        if (cases && a.kind == "case") { which = typing.findCase(ref p, ref c.types, type, ref a.text); }
        // When a key is missing, nothing in the map is lent.
        if (s.mark != "" && !(on_map && which == 0)) {
            if (s.mark == "ref") {
                checker.lend(ref p, mut ref c, held, "read", 0);
            } else {
                checker.lend(ref p, mut ref c, held, "change", 0);
            }
        }
        if (which >= 0) {
            checkBindings(ref p, mut ref c, ref a.names, a.at, ref a.text, type, which, ref s.mark);
        } else {
            for (ref syntax.Name n : a.names) { checker.declare(mut ref c, ref n.text, n.at, 0, true, true); }
        }
        checkBlock(ref p, mut ref c, ref a.body);
        checker.endScope(mut ref c, vars);
        checker.endLoans(mut ref c, loans);
        checker.joinStates(mut ref after, checker.save(ref c));
    }
    checker.restore(mut ref c, ref after);
}

void startLoop(mut ref checker.Checker c, int vars) {
    mut checker.State nothing = checker.unreached(ref c);
    while (nothing.moved.length > vars) { removeLast(mut ref nothing.moved); }
    add(mut ref c.loops, checker.Loop { leave: copy(ref nothing), again: nothing });
}

// Joins the ways around a loop. `skipped` is the state when its condition is false.
void endLoop(mut ref checker.Checker c, ref checker.State entry, ref checker.State skipped, boolean endless) {
    mut checker.Loop loop = orStop(removeLast(mut ref c.loops), "every loop was started");
    checker.joinStates(mut ref loop.again, checker.save(ref c));
    if (loop.again.reached) {
        for (int i = 0; i < entry.moved.length && i < loop.again.moved.length; i++) {
            if (loop.again.moved[i] > 0 && entry.moved[i] == 0) {
                messages.report(mut ref c.errors, loop.again.moved[i], "moved-in-loop",
                                "The next round of the loop would use this again, but it was given away.",
                                "Lend it with `ref`, or give away a `copy(ref ...)`.", ref c.vars[i].name);
            }
        }
    }
    checker.restore(mut ref c, ref skipped);
    if (endless) { c.reached = false; }
    checker.joinStates(mut ref loop.leave, checker.save(ref c));
    checker.restore(mut ref c, ref loop.leave);
}

void checkWhile(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Stmt s) {
    startLoop(mut ref c, c.vars.length);
    checker.State entry = checker.save(ref c);
    expressions.checkValue(ref p, mut ref c, s.value, 5);
    checker.State skipped = checker.save(ref c);
    checkBlock(ref p, mut ref c, ref s.body);
    boolean endless = p.exprs[s.value].kind == "literal" && p.exprs[s.value].op == "true";
    endLoop(mut ref c, ref entry, ref skipped, endless);
}

void checkCount(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Stmt s) {
    int vars = c.vars.length;
    int type = checker.resolve(ref p, mut ref c, s.type);
    expressions.checkValue(ref p, mut ref c, s.value, type);
    checker.declare(mut ref c, ref s.name, p.types[s.type].at, type, false, false);
    checker.useLastVar(mut ref c);
    startLoop(mut ref c, c.vars.length);
    checker.State entry = checker.save(ref c);
    expressions.checkValue(ref p, mut ref c, s.condition, 5);
    checker.State skipped = checker.save(ref c);
    checkBlock(ref p, mut ref c, ref s.body);
    int loop = c.loops.length - 1;
    checker.State now = checker.save(ref c);
    checker.joinStates(mut ref c.loops[loop].again, ref now);       // the step comes after every `continue` too
    checker.State again = copy(ref c.loops[loop].again);
    checker.restore(mut ref c, ref again);
    if (s.step >= 0) { expressions.checkValue(ref p, mut ref c, s.step, type); }
    endLoop(mut ref c, ref entry, ref skipped, false);
    checker.endScope(mut ref c, vars);
}

void checkEach(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Stmt s) {
    int e = s.value;
    long at = p.exprs[e].at;
    int vars = c.vars.length;
    int loans = c.loans.length;
    int item = checker.resolve(ref p, mut ref c, s.type);
    boolean copied = typing.isCopied(item) && s.op != "take";
    mut int list = 0;
    if (parser.isPlace(ref p, e) && (s.mark != "" || copied)) {
        list = expressions.checkPlace(ref p, mut ref c, e, false);
        if (s.mark == "mut ref") {
            if (list > 0) { checker.use(ref p, mut ref c, e, "lend to change", 0); }
            checker.lend(ref p, mut ref c, e, "change", 0);
        } else {
            if (list > 0) { checker.use(ref p, mut ref c, e, "lend", 0); }
            checker.lend(ref p, mut ref c, e, "read", 0);
        }
    } else if (s.mark == "ref" || copied) {
        list = expressions.look(ref p, mut ref c, e, 0);
    } else {
        if (s.mark == "mut ref") {
            messages.report(mut ref c.errors, at, "needs-variable",
                            "This loop changes the items, so it needs a variable.",
                            "Put the list in a `mut` variable first.", "");
        }
        mut int want = 0;
        if (item > 0) { want = typing.makeType(mut ref c.types, "List", -1, item, 0); }
        list = expressions.checkValue(ref p, mut ref c, e, want);
    }
    if (list > 0 && typing.kindOf(ref c.types, list) != "List") {
        mut String fix = "";
        if (typing.kindOf(ref c.types, list) == "Map") { fix = "Go through `keys(ref map)`."; }
        messages.reportTypes(mut ref c.errors, at, "not-a-list", "This kind of loop goes through a list.", ref fix, "",
                             typing.typeName(ref p, ref c.types, list));
    } else if (list > 0 && item > 0 && c.types.rows[list].a != item) {
        messages.reportTypes(mut ref c.errors, p.types[s.type].at, "type-mismatch",
                             "The items of the list have another type.",
                             "", typing.typeName(ref p, ref c.types, c.types.rows[list].a),
                             typing.typeName(ref p, ref c.types, item));
    }
    // Each round has its own item, which may be given away.
    checker.State entry = checker.save(ref c);
    checker.declare(mut ref c, ref s.name, p.types[s.type].at, item, s.mark == "mut ref", s.mark != "");
    checker.useLastVar(mut ref c);
    startLoop(mut ref c, vars);
    checkBlock(ref p, mut ref c, ref s.body);
    endLoop(mut ref c, ref entry, ref entry, false);
    checker.endScope(mut ref c, vars);
    checker.endLoans(mut ref c, loans);
}

void checkReturn(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Stmt s) {
    int want = expressions.resultOf(ref p, ref c);
    if (s.value >= 0 && want == 6) {
        messages.reportRelated(mut ref c.errors, p.exprs[s.value].at, "return-value", "This function returns nothing.",
                               "Write `return;`, or change the type that the function returns.", "",
                               p.decls[c.current].at);
        expressions.checkValue(ref p, mut ref c, s.value, 0);
    } else if (s.value >= 0) {
        expressions.checkValue(ref p, mut ref c, s.value, want);
    } else if (want != 6) {
        mut String fix = "";
        if (typing.kindOf(ref c.types, want) == "Result" && c.types.rows[want].a == 6) {
            fix = "Write `return Ok();`.";
        }
        messages.reportTypes(mut ref c.errors, s.at, "return-value", "This function must return a value.", ref fix,
                             typing.typeName(ref p, ref c.types, want), "");
    }
    c.reached = false;
}

void checkExprStatement(ref syntax.Tree p, mut ref checker.Checker c, int e) {
    if (p.exprs[e].kind != "call" && p.exprs[e].kind != "try") {
        expressions.look(ref p, mut ref c, e, 0);
        messages.report(mut ref c.errors, p.exprs[e].at, "unused-value",
                        "This value is worked out, but nothing is done with it.",
                        "Store it in a variable, or remove it.", "");
        return;
    }
    int type = expressions.checkExpr(ref p, mut ref c, e, 6, true);
    if (typing.kindOf(ref c.types, type) == "Result") {
        messages.report(mut ref c.errors, p.exprs[e].at, "unused-result",
                        "This `Result` is ignored, so a failure would be lost.",
                        "Add `?`, or handle it with a `switch`.", "");
    }
    if (p.exprs[e].kind == "call" && p.exprs[e].text == "stop" && checker.calledFunction(ref p, ref c, e) < 0) {
        c.reached = false;
    }
}

void checkIf(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Stmt s) {
    mut checker.State after = checker.unreached(ref c);
    mut boolean has_else = false;
    for (ref syntax.Arm a : s.arms) {
        if (a.kind == "else") {
            has_else = true;
            checkBlock(ref p, mut ref c, ref a.body);
            checker.joinStates(mut ref after, checker.save(ref c));
        } else {
            expressions.checkValue(ref p, mut ref c, a.condition, 5);
            checker.State skipped = checker.save(ref c);
            checkBlock(ref p, mut ref c, ref a.body);
            checker.joinStates(mut ref after, checker.save(ref c));
            checker.restore(mut ref c, ref skipped);
        }
    }
    if (!has_else) { checker.joinStates(mut ref after, checker.save(ref c)); }
    checker.restore(mut ref c, ref after);
}

void checkStatement(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Stmt s) {
    switch (ref s.kind) {
        case "declare" -> {
            int type = checker.resolve(ref p, mut ref c, s.type);
            expressions.checkValue(ref p, mut ref c, s.value, type);
            checker.declare(mut ref c, ref s.name, p.types[s.type].at, type, s.mark == "mut", false);
        }
        case "assign" -> { checkAssign(ref p, mut ref c, ref s); }
        case "expr" -> { checkExprStatement(ref p, mut ref c, s.value); }
        case "if" -> { checkIf(ref p, mut ref c, ref s); }
        case "while" -> { checkWhile(ref p, mut ref c, ref s); }
        case "count" -> { checkCount(ref p, mut ref c, ref s); }
        case "each" -> { checkEach(ref p, mut ref c, ref s); }
        case "switch" -> { checkSwitch(ref p, mut ref c, ref s); }
        case "return" -> { checkReturn(ref p, mut ref c, ref s); }
        default -> {
            checker.State now = checker.save(ref c);
            int loop = c.loops.length - 1;
            if (s.kind == "break") {
                checker.joinStates(mut ref c.loops[loop].leave, ref now);
            } else {
                checker.joinStates(mut ref c.loops[loop].again, ref now);
            }
            c.reached = false;
        }
    }
}

void checkBlock(ref syntax.Tree p, mut ref checker.Checker c, ref List<syntax.Stmt> block) {
    int vars = c.vars.length;
    for (ref syntax.Stmt s : block) { checkStatement(ref p, mut ref c, ref s); }
    checker.endScope(mut ref c, vars);
}

// ---- Declarations ----

void checkContract(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.Contract k) {
    int vars = c.vars.length;
    int result = expressions.resultOf(ref p, ref c);
    c.in_contract = true;
    if (k.ensures_ && result != 6) { checker.declare(mut ref c, "result", k.at, result, false, true); }
    if (k.only_case != "") {
        int which = typing.findCase(ref p, ref c.types, result, ref k.only_case);
        if (which >= 0) {
            checkBindings(ref p, mut ref c, ref k.names, k.at, ref k.only_case, result, which, "ref");
        } else {
            messages.reportTypes(mut ref c.errors, k.at, "unknown-case",
                                 "The function does not return a value with this case.", "",
                                 typing.typeName(ref p, ref c.types, result), ref k.only_case);
            expressions.suggestCase(ref p, mut ref c, k.at, result, ref k.only_case);
            for (ref syntax.Name n : k.names) { checker.declare(mut ref c, ref n.text, n.at, 0, false, true); }
        }
    }
    expressions.checkValue(ref p, mut ref c, k.value, 5);
    checker.endScope(mut ref c, vars);
    c.in_contract = false;
}

public void checkFunction(ref syntax.Tree p, mut ref checker.Checker c, int f) {
    c.current = f;
    checker.useTypeParams(ref p, mut ref c, f);
    c.vars = [];
    c.loans = [];
    c.loops = [];
    c.reached = true;
    for (ref syntax.Param param : p.decls[f].params) {
        if (param.decl >= 0) { continue; }
        checker.declare(mut ref c, ref param.name, param.at, c.types.written[param.type],
                        param.mark == "mut" || param.mark == "mut ref", param.mark == "ref" || param.mark == "mut ref");
        checker.useLastVar(mut ref c);
    }
    for (ref syntax.Contract k : p.decls[f].contracts) {
        if (!k.ensures_) { checkContract(ref p, mut ref c, ref k); }
    }
    checkBlock(ref p, mut ref c, ref p.decls[f].body);
    int result = expressions.resultOf(ref p, ref c);
    if (c.reached && result > 0 && result != 6) {
        mut String fix = "Return a value on every path.";
        if (c.types.rows[result].a == 6) { fix = "End it with `return Ok();`."; }
        messages.reportTypes(mut ref c.errors, p.decls[f].at, "missing-return",
                             "This function can end without returning a value.", ref fix,
                             typing.typeName(ref p, ref c.types, result), "");
    }
    // A promise cannot mention what the function may have given away by then.
    for (mut ref checker.Var v : c.vars) { v.moved = v.ever_moved; }
    for (ref syntax.Contract k : p.decls[f].contracts) {
        if (k.ensures_) { checkContract(ref p, mut ref c, ref k); }
    }
}

void checkRepeated(mut ref messages.Errors errors, ref List<syntax.Param> list, ref String message) {
    for (int i = 0; i < list.length; i++) {
        for (int j = 0; j < i; j++) {
            if (list[i].name == list[j].name) {
                messages.reportRelated(mut ref errors, list[i].at, "repeated-name", ref message, "", ref list[i].name,
                                       list[j].at);
            }
        }
    }
}

// Is there a `wanted` inside `from`, with nothing but structs in between?
boolean containsStruct(ref syntax.Tree p, ref typing.Types t, int from, int wanted, mut ref Map<int, boolean> seen) {
    if (has(ref seen, from)) { return false; }
    put(mut ref seen, from, true);
    for (ref syntax.Param f : p.decls[from].params) {
        int type = t.written[f.type];
        if (t.rows[type].kind == "struct") {
            int inner = t.rows[type].decl;
            if (inner == wanted || containsStruct(ref p, ref t, inner, wanted, mut ref seen)) { return true; }
        }
    }
    return false;
}

// Something public cannot mention a type that other files cannot name.
void checkPublicType(ref syntax.Tree p, mut ref checker.Checker c, int node, int type) {
    if (type <= 7) { return; }
    int decl = c.types.rows[type].decl;
    if (decl >= 0 && !p.decls[decl].public_) {
        messages.reportRelated(mut ref c.errors, p.types[node].at, "private-type",
                               "Other files can use this declaration, but not this type.",
                               "Write `public` before the type too.", ref p.decls[decl].name, p.decls[decl].at);
    }
    if (p.types[node].first >= 0) { checkPublicType(ref p, mut ref c, p.types[node].first, c.types.rows[type].a); }
    if (p.types[node].second >= 0) { checkPublicType(ref p, mut ref c, p.types[node].second, c.types.rows[type].b); }
}

// Every `T` must occur where a call can show what it is.
void checkTypeParams(ref syntax.Tree p, mut ref checker.Checker c, int n) {
    checker.useTypeParams(ref p, mut ref c, n);
    for (ref syntax.TypeParam t : p.decls[n].type_params) {
        mut boolean used = usesType(ref p, p.decls[n].result, ref t.name);
        for (ref syntax.Param param : p.decls[n].params) { used = used || usesType(ref p, param.type, ref t.name); }
        for (ref syntax.Param param : p.decls[n].params) {
            if (param.decl >= 0) {
                for (ref syntax.Param inner : p.decls[param.decl].params) {
                    used = used || usesType(ref p, inner.type, ref t.name);
                }
            }
        }
        if (!used) {
            messages.report(mut ref c.errors, t.at, "needs-type", "No parameter and no result mentions this type.",
                            "Remove it, because a call could not say what it is.", ref t.name);
        }
        int old = checker.lookUp(ref c, ref c.structs, t.at, "", ref t.name);
        int other = checker.lookUp(ref c, ref c.enums, t.at, "", ref t.name);
        if (old >= 0) { repeatedType(ref p, mut ref c, ref t, old); }
        if (other >= 0) { repeatedType(ref p, mut ref c, ref t, other); }
    }
}

void repeatedType(ref syntax.Tree p, mut ref checker.Checker c, ref syntax.TypeParam t, int old) {
    messages.reportRelated(mut ref c.errors, t.at, "repeated-name", "This name is already declared.",
                           "Choose another name.", ref t.name, p.decls[old].at);
}

boolean usesType(ref syntax.Tree p, int node, ref String name) {
    if (node < 0) { return false; }
    return (p.types[node].name == name && p.types[node].prefix == "") || usesType(ref p, p.types[node].first, ref name)
        || usesType(ref p, p.types[node].second, ref name);
}

void checkDeclaration(ref syntax.Tree p, mut ref checker.Checker c, int n, ref syntax.Decl d,
                      mut ref Map<String, long> functions, mut ref Map<String, long> types) {
    checkTypeParams(ref p, mut ref c, n);
    mut long old = 0;
    String key = checker.declKey(messages.fileOf(d.at), ref d.name);
    if (d.kind == "function") {
        old = orElse(get(ref functions, ref key), 0);
        if (old == 0) { put(mut ref functions, key, d.at); }
    } else if (d.kind != "parameter") {
        old = orElse(get(ref types, ref key), 0);
        if (old == 0) { put(mut ref types, key, d.at); }
    }
    if (old > 0) {
        messages.reportRelated(mut ref c.errors, d.at, "repeated-name", "This name is already declared.",
                               "Choose another name.", ref d.name, old);
    }
    for (ref syntax.Param param : d.params) {
        int type = checker.resolve(ref p, mut ref c, param.type);
        if (d.public_) { checkPublicType(ref p, mut ref c, param.type, type); }
    }
    int result = checker.resolve(ref p, mut ref c, d.result);
    if (d.public_) { checkPublicType(ref p, mut ref c, d.result, result); }
    if (d.kind == "struct") {
        checkRepeated(mut ref c.errors, ref d.params, "This struct already has a field with this name.");
    }
    for (int i = 0; i < d.cases.length; i++) {
        for (ref syntax.Param v : d.cases[i].values) {
            int type = checker.resolve(ref p, mut ref c, v.type);
            if (d.public_) { checkPublicType(ref p, mut ref c, v.type, type); }
        }
        checkRepeated(mut ref c.errors, ref d.cases[i].values, "This case already has a value with this name.");
        for (int j = 0; j < i; j++) {
            if (d.cases[i].name == d.cases[j].name) {
                messages.reportRelated(mut ref c.errors, d.cases[i].at, "repeated-name",
                                       "This enum already has a case with this name.", "", ref d.cases[i].name,
                                       d.cases[j].at);
            }
        }
    }
}

void checkDeclarations(ref syntax.Tree p, mut ref checker.Checker c) {
    mut Map<String, long> functions = Map {};
    mut Map<String, long> types = Map {};
    for (int n = 0; n < p.decls.length; n++) {
        checkDeclaration(ref p, mut ref c, n, ref p.decls[n], mut ref functions, mut ref types);
    }
    for (int i = 0; i < p.decls.length; i++) {
        mut Map<int, boolean> seen = Map {};
        if (p.decls[i].kind == "struct" && containsStruct(ref p, ref c.types, i, i, mut ref seen)) {
            messages.report(mut ref c.errors, p.decls[i].at, "infinite-struct",
                            "This struct contains itself, so it would never end.",
                            "Put the inner one in an `Option` or a `List`.", ref p.decls[i].name);
        }
    }
}

boolean callsOneThatActs(ref checker.Checker c, int f) {
    for (int to : c.callees[f]) {
        if (c.acts[to]) { return true; }
    }
    return false;
}

public void check(ref syntax.Tree p, mut ref checker.Checker c, boolean needs_main) {
    checkDeclarations(ref p, mut ref c);
    for (int i = 0; i < p.decls.length; i++) {
        if (p.decls[i].kind == "function") { checkFunction(ref p, mut ref c, i); }
    }
    if (needs_main && !has(ref c.functions, "main")) {
        messages.report(mut ref c.errors, messages.place(0, 1, 1), "no-main",
                        "A program starts at `main`, but there is none.", "Add `void main() { ... }`.", "");
    }
    // A function acts if anything that it calls does.
    mut boolean changed = true;
    while (changed) {
        changed = false;
        for (int i = 0; i < p.decls.length; i++) {
            if (!c.acts[i] && callsOneThatActs(ref c, i)) {
                c.acts[i] = true;
                changed = true;
            }
        }
    }
    checkTodos(ref p, mut ref c, 0);
}

// Looks at the calls in contracts from number `first` on. What they call must not act.
public void checkTodos(ref syntax.Tree p, mut ref checker.Checker c, int first) {
    for (int i = c.todos.length - 1; i >= first; i--) {
        int e = c.todos[i].call;
        if (c.acts[c.todos[i].to]) {
            messages.reportRelated(mut ref c.errors, p.exprs[e].at, "contract-changes",
                                   "A contract cannot print or read input.", "", ref p.exprs[e].text,
                                   p.decls[c.todos[i].to].at);
        }
    }
}
