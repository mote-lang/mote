// What the checker knows while it reads a program: names, calls, variables, loans and types.

import messages;
import syntax;
import library;
import parser;
import typing;

// ---- Checker ----
// Checks types, ownership and contracts. It visits every expression in the order in which the
// generated code will evaluate it, because its idea of what has been moved depends on that order.

public struct Var {
    String name;
    long at;
    int type;
    boolean can_change;
    boolean borrowed;
    boolean used;
    long moved;                 // where it was given away, or 0
    long ever_moved;
}

// A place is a variable and the fields after it, up to the first `[`. Behind that, everything counts
// as the whole list, because the position is only known when the program runs.
public struct Place { int variable; List<String> fields; }

public struct Loan {
    Place place;
    String kind;                // `read`: it may be read. `argument`: `mut ref` in a call whose arguments are
    int call;                   // still being worked out, so it may be read. `change`: it may not be used
    long at;
}

public struct State {                  // what is known at one point of a function
    boolean reached;
    List<long> moved;           // for each variable
}

public struct Loop {
    State leave;                // joined from every `break`
    State again;                // and from every `continue`
}

public struct Todo { int call; int to; }

// A call of an open function: one for any type, or one that is given functions. Each type and each function that
// such a call names gets its own copy of it: see check/instances.mt.
public struct Want { int call; int to; List<int> types; List<int> functions; }

public struct Checker {
    typing.Types types;
    messages.Errors errors;
    List<int> expr_type;        // the type of each expression
    List<int> expr_to;          // the wider number type that it is converted to, or 0
    Map<int, boolean> bad;      // calls that were already reported
    Map<String, int> imports;   // the file that a module name means: see `importKey`. -1 if it was not found
    Map<String, int> functions; // these three have the names of all files: see `declKey`
    Map<String, int> structs;
    Map<String, int> enums;
    Map<String, int> type_params;   // each `T` of the function being checked
    Map<String, int> function_params;   // and each function that it is given
    List<Want> wants;
    List<Var> vars;
    List<Loan> loans;
    int calls;                  // numbers the calls, to tell the arguments of one from another
    boolean reached;
    boolean in_contract;
    List<Loop> loops;
    int current;                // the function being checked
    List<Todo> todos;           // calls in contracts, checked once all functions are known
    List<boolean> acts;         // whether each function prints or reads input
    List<List<int>> callees;
    int trusted;                // expressions before this one belong to the runtime
    int trusted_decls;          // and declarations before this one
}

public String declKey(int file, ref String name) {
    if (file == 0) { return copy(ref name); }
    return toString(file) + "." + name;
}

String importKey(long at, ref String name) { return toString(messages.fileOf(at)) + " " + name; }

// The number of the file with this path, or -1.
public int findPath(ref List<String> paths, ref String path) {
    for (int i = 1; i < paths.length; i++) {
        if (paths[i] == path) { return i; }
    }
    return -1;
}

// The file that a name written at `at` belongs to, or -1 if its module is not known.
int fileMeant(ref Checker c, long at, ref String prefix) {
    if (prefix == "") { return messages.fileOf(at); }
    return orElse(get(ref c.imports, importKey(at, ref prefix)), -1);
}

// Finds a name written at `at` in one of the tables of the checker. The result is -1 if it is not there.
public int lookUp(ref Checker c, ref Map<String, int> table, long at, ref String prefix, ref String name) {
    return orElse(get(ref table, declKey(fileMeant(ref c, at, ref prefix), ref name)), -1);
}

// The names of this kind that could be written at `at`, after `module`.
public List<String> visible(ref syntax.Tree p, ref Checker c, ref String kind, long at, ref String prefix) {
    mut List<String> names = [];
    int file = fileMeant(ref c, at, ref prefix);
    for (ref syntax.Decl d : p.decls) {
        if (d.kind == kind && messages.fileOf(d.at) == file && (prefix == "" || d.public_)) {
            add(mut ref names, copy(ref d.name));
        }
    }
    return names;
}

// Reports the use of something that another file keeps for itself.
public void checkPublic(ref syntax.Tree p, mut ref messages.Errors errors, long at, ref String prefix, int decl) {
    if (prefix != "" && !p.decls[decl].public_) {
        messages.reportRelated(mut ref errors, at, "private-name", "Only its own file can use this.",
                               "Write `public` before its declaration, if other files should use it.",
                               ref p.decls[decl].name, p.decls[decl].at);
    }
}

public Checker makeChecker(ref syntax.Tree p) {
    mut Checker c = Checker {
        types: typing.makeTypes(p.types.length), errors: messages.Errors { list: [], budget: 5_000_000 }, expr_type: [],
        expr_to: [], bad: Map {},
        imports: Map {}, functions: Map {}, structs: Map {}, enums: Map {},
        type_params: Map {}, function_params: Map {}, wants: [], vars: [], loans: [], calls: 0,
        reached: true,
        in_contract: false, loops: [], current: -1, todos: [], acts: [], callees: [], trusted: 0, trusted_decls: 0
    };
    for (int i = 0; i < p.exprs.length; i++) {
        add(mut ref c.expr_type, 0);
        add(mut ref c.expr_to, 0);
    }
    for (ref syntax.Import i : p.imports) {
        put(mut ref c.imports, importKey(i.at, ref i.name), findPath(ref p.paths, ref i.path));
    }
    for (int i = 0; i < p.decls.length; i++) {
        String name = declKey(messages.fileOf(p.decls[i].at), ref p.decls[i].name);
        add(mut ref c.acts, false);
        add(mut ref c.callees, []);
        if (p.decls[i].kind == "function") {
            if (!has(ref c.functions, ref name)) { put(mut ref c.functions, name, i); }
        } else if (p.decls[i].kind == "struct") {
            if (!has(ref c.structs, ref name)) { put(mut ref c.structs, name, i); }
        } else if (p.decls[i].kind == "enum" && !has(ref c.enums, ref name)) {
            put(mut ref c.enums, name, i);
        }
    }
    return c;
}

// ---- Calls: compares each one with the function it names ----

// How a built-in function takes each argument: `m` for `mut ref`, `r` for `ref`, `v` for the value
// itself, and `a` where it depends on the type.
Map<String, String> builtinMarks() {
    mut Map<String, String> marks = Map {};
    put(mut ref marks, "print", "a");
    put(mut ref marks, "readInput", "");
    put(mut ref marks, "readBytes", "");
    put(mut ref marks, "writeBytes", "r");
    put(mut ref marks, "add", "mv");
    put(mut ref marks, "insert", "mvv");
    put(mut ref marks, "removeLast", "m");
    put(mut ref marks, "removeAt", "mv");
    put(mut ref marks, "swap", "mvv");
    put(mut ref marks, "sort", "m");
    put(mut ref marks, "put", "mvv");
    put(mut ref marks, "get", "ra");
    put(mut ref marks, "has", "ra");
    put(mut ref marks, "remove", "ma");
    put(mut ref marks, "keys", "r");
    put(mut ref marks, "countBytes", "r");
    put(mut ref marks, "countChars", "r");
    put(mut ref marks, "split", "rr");
    put(mut ref marks, "join", "rr");
    put(mut ref marks, "find", "rr");
    put(mut ref marks, "slice", "rvv");
    put(mut ref marks, "chars", "r");
    put(mut ref marks, "toBytes", "r");
    put(mut ref marks, "fromBytes", "r");
    put(mut ref marks, "trim", "r");
    put(mut ref marks, "copy", "r");
    put(mut ref marks, "orElse", "vv");
    put(mut ref marks, "orStop", "vr");
    put(mut ref marks, "orFail", "vr");
    put(mut ref marks, "stop", "r");
    put(mut ref marks, "toInt", "v");
    put(mut ref marks, "toLong", "v");
    put(mut ref marks, "toDouble", "v");
    put(mut ref marks, "toByte", "v");
    put(mut ref marks, "toString", "v");
    put(mut ref marks, "parseInt", "r");
    put(mut ref marks, "parseLong", "r");
    put(mut ref marks, "parseDouble", "r");
    return marks;
}

// Built-in functions that reach the network. Only the library that comes with Mote can call them, so a file that
// uses the network shows it with `import std/http;`. Elsewhere these names mean nothing.
Map<String, String> libraryMarks() {
    mut Map<String, String> marks = Map {};
    put(mut ref marks, "netListen", "v");
    put(mut ref marks, "netAccept", "v");
    put(mut ref marks, "netRead", "vv");
    put(mut ref marks, "netWrite", "vrv");
    put(mut ref marks, "netReady", "rv");
    put(mut ref marks, "netFinish", "v");
    put(mut ref marks, "netClose", "v");
    put(mut ref marks, "netTime", "");
    return marks;
}

void checkArgument(ref syntax.Tree p, mut ref messages.Errors errors, ref syntax.Item arg, ref String wanted,
                   long declared) {
    boolean named = parser.isPlace(ref p, arg.value);
    mut String code = "";
    mut String message = "";
    mut String fix = "";
    if (arg.mark != "" && !named) {
        code = "ref-not-needed";
        message = "This value has no name yet, so it is lent without a mark.";
        fix = "Remove the `ref`.";
        if (wanted == "m") {
            code = "needs-variable";
            message = "This function changes its argument, so it needs a variable.";
            fix = "Put the value in a `mut` variable first.";
        }
    } else if (wanted == "a" || (wanted == "r" && arg.mark != "")) {
        if (arg.mark != "mut ref") { return; }
        code = "wrong-mark";
        message = "This function only reads its argument.";
        fix = "Write `ref` instead of `mut ref`.";
    } else if (wanted == "m" && arg.mark != "mut ref") {
        message = "This function changes its argument.";
        if (named) {
            code = "missing-mark";
            fix = "Write `mut ref` before it.";
        } else {
            code = "needs-variable";
            fix = "Put the value in a `mut` variable first, and lend that.";
        }
    } else if (wanted == "r" && named) {
        code = "missing-mark";
        message = "This function borrows its argument to read it.";
        fix = "Write `ref` before it.";
    } else if (wanted == "v" && arg.mark != "") {
        code = "wrong-mark";
        message = "This function takes the value itself, and does not borrow it.";
        fix = "Remove the mark to give the value away, or pass `copy(ref ...)`.";
    } else if (wanted == "f" && arg.mark != "") {
        code = "ref-not-needed";
        message = "A function is passed without a mark.";
        fix = "Remove the mark.";
    } else {
        return;
    }
    messages.reportRelated(mut ref errors, arg.at, ref code, ref message, ref fix, "", declared);
}

String letterOf(ref String mark) {
    if (mark == "ref") { return "r"; }
    if (mark == "mut ref") { return "m"; }
    if (mark == "function") { return "f"; }
    return "v";
}

// The operations that only the runtime can name: the types of their arguments and of their result.
// `l` long, `i` int, `d` double, `b` boolean, `v` nothing, and `x` lends anything.
public String rawForm(ref String name) {
    switch (ref name) {
        case "$load1" -> { return "l>i"; }
        case "$load4" -> { return "l>i"; }
        case "$load8" -> { return "l>l"; }
        case "$store1" -> { return "ll>v"; }
        case "$store4" -> { return "ll>v"; }
        case "$store8" -> { return "ll>v"; }
        case "$copy" -> { return "lll>v"; }
        case "$fill" -> { return "lll>v"; }
        case "$address" -> { return "x>l"; }
        case "$system" -> { return "lllllll>l"; }
        case "$global" -> { return "l>l"; }
        case "$call" -> { return "lll>v"; }
        case "$mul" -> { return "ll>l"; }
        case "$xor" -> { return "ll>l"; }
        case "$and" -> { return "ll>l"; }
        case "$shift" -> { return "ll>l"; }
        case "$bits" -> { return "d>l"; }
        case "$real" -> { return "l>d"; }
        case "$linux" -> { return ">b"; }
        case "$arm" -> { return ">b"; }
        case "$handler" -> { return ">l"; }
        default -> { return ""; }
    }
}

public int rawType(ref String letter) {
    switch (ref letter) {
        case "l" -> { return 2; }
        case "i" -> { return 1; }
        case "d" -> { return 3; }
        case "b" -> { return 5; }
        case "v" -> { return 6; }
        default -> { return 0; }
    }
}

// The function of the program that a call means, or -1 for a built-in one. A program may replace a built-in
// function, but only for itself and not for the runtime.
public int calledFunction(ref syntax.Tree p, ref Checker c, int e) {
    if (p.exprs[e].callee >= 0) { return p.exprs[e].callee; }
    if (e < c.trusted && slice(ref p.exprs[e].text, 0, 1) != "$") { return -1; }
    return lookUp(ref c, ref c.functions, p.exprs[e].at, ref p.exprs[e].prefix, ref p.exprs[e].text);
}

Option<String> marksOf(ref Map<String, String> builtins, ref String name) {
    String form = rawForm(ref name);
    if (form == "") { return get(ref builtins, ref name); }
    mut String marks = "";
    for (String letter : chars(split(ref form, ">")[0])) {
        if (letter == "x") { marks += "r"; } else { marks += "v"; }
    }
    return Some(marks);
}

public void checkCalls(ref syntax.Tree p, mut ref Checker c, mut ref messages.Errors errors) {
    Map<String, String> builtins = builtinMarks();
    Map<String, String> powers = libraryMarks();
    for (int k = p.calls.length - 1; k >= 0; k--) {
        int e = p.calls[k];
        mut List<String> marks = [];
        mut List<long> declared = [];
        mut long at = 0;
        int f = calledFunction(ref p, ref c, e);
        String prefix = copy(ref p.exprs[e].prefix);
        if (f >= 0) {
            at = p.decls[f].at;
            checkPublic(ref p, mut ref errors, p.exprs[e].at, ref prefix, f);
            for (ref syntax.Param param : p.decls[f].params) {
                add(mut ref marks, letterOf(ref param.mark));
                add(mut ref declared, param.at);
            }
        } else if (prefix != "") {
            put(mut ref c.bad, e, true);
            if (fileMeant(ref c, p.exprs[e].at, ref prefix) < 0) { continue; }      // this was reported already
            messages.report(mut ref errors, p.exprs[e].at, "unknown-function",
                            "This module has no function with this name.", "Check the spelling.", ref p.exprs[e].text);
            messages.suggest(mut ref errors, p.exprs[e].at, ref p.exprs[e].text,
                             visible(ref p, ref c, "function", p.exprs[e].at, ref prefix));
            continue;
        } else {
            mut Option<String> known = marksOf(ref builtins, ref p.exprs[e].text);
            int file = messages.fileOf(p.exprs[e].at);
            if (file > 0 && has(ref powers, ref p.exprs[e].text) && slice(p.paths[file] + "    ", 0, 4) == "std/") {
                known = get(ref powers, ref p.exprs[e].text);
            }
            switch (ref known) {
                case Some(letters) -> { marks = chars(ref letters); }
                case None -> {
                    put(mut ref c.bad, e, true);
                    messages.report(mut ref errors, p.exprs[e].at, "unknown-function",
                                    "There is no function with this name.",
                                    library.fixFor(ref p.exprs[e].text, "Declare it, or use a built-in function."),
                                    ref p.exprs[e].text);
                    mut List<String> names = visible(ref p, ref c, "function", p.exprs[e].at, "");
                    for (String name : keys(ref builtins)) { add(mut ref names, name); }
                    messages.suggest(mut ref errors, p.exprs[e].at, ref p.exprs[e].text, ref names);
                    continue;
                }
            }
        }
        for (int i = 0; i < marks.length && i < p.exprs[e].items.length; i++) {
            mut long where = 0;
            if (f >= 0) { where = declared[i]; }
            checkArgument(ref p, mut ref errors, ref p.exprs[e].items[i], ref marks[i], where);
        }
        if (marks.length != p.exprs[e].items.length) {
            put(mut ref c.bad, e, true);
            messages.reportRelated(mut ref errors, p.exprs[e].at, "wrong-argument-count",
                                   "This call does not have the number of arguments that the function takes.", "",
                                   ref p.exprs[e].text, at);
        }
    }
}

// ---- Variables and scopes ----

public int findVar(ref Checker c, ref String name) {
    for (int i = c.vars.length - 1; i >= 0; i--) {
        if (c.vars[i].name == name) { return i; }
    }
    return -1;
}

public void declare(mut ref Checker c, ref String name, long at, int type, boolean can_change, boolean borrowed) {
    int old = findVar(ref c, ref name);
    if (c.current >= c.trusted_decls && has(ref c.imports, importKey(at, ref name))) {
        messages.report(mut ref c.errors, at, "repeated-name", "This is the name of an imported module.",
                        "Choose another name.", ref name);
    }
    if (has(ref c.function_params, ref name)) {
        messages.report(mut ref c.errors, at, "repeated-name", "This is the name of a function that was passed.",
                        "Choose another name.", ref name);
    }
    if (old >= 0) {
        messages.reportRelated(mut ref c.errors, at, "repeated-name", "A variable with this name is still in use.",
                               "Choose another name.", ref name, c.vars[old].at);
    }
    add(mut ref c.vars, Var {
        name: copy(ref name), at: at, type: type, can_change: can_change, borrowed: borrowed, used: false,
        moved: 0, ever_moved: 0
    });
}

public void useLastVar(mut ref Checker c) { c.vars[c.vars.length - 1].used = true; }

// Ends a scope: forgets the variables after the first `n`.
public void endScope(mut ref Checker c, int n) {
    for (int i = n; i < c.vars.length; i++) {
        if (!c.vars[i].used && !c.vars[i].borrowed && typing.kindOf(ref c.types, c.vars[i].type) == "Result") {
            messages.report(mut ref c.errors, c.vars[i].at, "unused-result",
                            "This `Result` is never looked at, so a failure would be lost.", "Use `?` or a `switch`.",
                            ref c.vars[i].name);
        }
    }
    while (c.vars.length > n) { removeLast(mut ref c.vars); }
}

public void endLoans(mut ref Checker c, int n) {
    while (c.loans.length > n) { removeLast(mut ref c.loans); }
}

// ---- States ----

public State save(ref Checker c) {
    mut List<long> moved = [];
    for (ref Var v : c.vars) { add(mut ref moved, v.moved); }
    return State { reached: c.reached, moved: moved };
}

public State unreached(ref Checker c) {
    mut State s = save(ref c);
    s.reached = false;
    return s;
}

public void restore(mut ref Checker c, ref State s) {
    c.reached = s.reached;
    for (int i = 0; i < s.moved.length && i < c.vars.length; i++) { c.vars[i].moved = s.moved[i]; }
}

// Adds the state `now` to `s`: a variable that was moved on one way here counts as moved.
public void joinStates(mut ref State s, ref State now) {
    if (!now.reached) { return; }
    for (int i = 0; i < s.moved.length; i++) {
        if (!s.reached || s.moved[i] == 0) { s.moved[i] = now.moved[i]; }
    }
    s.reached = true;
}

// ---- Places and loans ----

Place placeOf(ref syntax.Tree p, ref Checker c, int e) {
    mut List<String> back = [];             // from the last field to the first
    mut int x = e;
    while (p.exprs[x].kind != "name") {
        if (p.exprs[x].kind == "index") { back = []; } else { add(mut ref back, copy(ref p.exprs[x].text)); }
        x = p.exprs[x].left;
    }
    mut List<String> fields = [];
    for (int i = back.length - 1; i >= 0; i--) { add(mut ref fields, copy(ref back[i])); }
    return Place { variable: findVar(ref c, ref p.exprs[x].text), fields: fields };
}

boolean overlap(ref Place a, ref Place b) {
    if (a.variable != b.variable) { return false; }
    for (int i = 0; i < a.fields.length && i < b.fields.length; i++) {
        if (a.fields[i] != b.fields[i]) { return false; }
    }
    return true;
}

public void lend(ref syntax.Tree p, mut ref Checker c, int e, String kind, int call) {
    if (!parser.isPlace(ref p, e)) { return; }
    Place place = placeOf(ref p, ref c, e);
    if (place.variable >= 0) {
        add(mut ref c.loans, Loan { place: place, kind: kind, call: call, at: p.exprs[e].at });
    }
}

long startOf(ref syntax.Tree p, int e) {
    mut int root = e;
    while (p.exprs[root].kind == "field" || p.exprs[root].kind == "index") { root = p.exprs[root].left; }
    return p.exprs[root].at;
}

// Checks that the place `e` may be used in this way now: `read`, `change`, `move`, `lend` or `lend to change`.
public void use(ref syntax.Tree p, mut ref Checker c, int e, ref String access, int call) {
    Place place = placeOf(ref p, ref c, e);
    int v = place.variable;
    if (v < 0) { return; }
    long at = startOf(ref p, e);
    if (c.vars[v].moved > 0) {
        messages.reportRelated(mut ref c.errors, at, "used-after-move",
                               "This value was given away, so it cannot be used here.",
                               "Lend it with `ref` where it was given away, or give away a `copy(ref ...)`.",
                               ref c.vars[v].name, c.vars[v].moved);
        return;
    }
    if (access == "change" || access == "lend to change") {
        if (c.in_contract) {
            messages.report(mut ref c.errors, at, "contract-changes", "A contract cannot change anything.", "",
                            ref c.vars[v].name);
            return;
        }
        if (p.exprs[e].kind == "field" && typing.kindOf(ref c.types, c.expr_type[p.exprs[e].left]) != "struct") {
            messages.report(mut ref c.errors, p.exprs[e].at, "bad-assignment", "`length` cannot be changed like this.",
                            "Use functions such as `add` and `removeLast`.", "");
            return;
        }
        if (!c.vars[v].can_change) {
            mut String fix = "Declare it with `mut`.";
            if (c.vars[v].borrowed) { fix = "It was lent only to be read. Lend it with `mut ref` instead."; }
            messages.reportRelated(mut ref c.errors, at, "not-mutable", "This variable cannot change.", ref fix,
                                   ref c.vars[v].name, c.vars[v].at);
            return;
        }
    }
    for (int i = c.loans.length - 1; i >= 0; i--) {
        if (!overlap(ref c.loans[i].place, ref place)) { continue; }
        if (c.loans[i].kind == "read" && (access == "read" || access == "lend")) { continue; }
        if (c.loans[i].kind == "argument"
            && (access == "read" || (access == "lend" && c.loans[i].call != call))) { continue; }
        messages.reportRelated(mut ref c.errors, at, "still-lent",
                               "This is still lent to a loop, a `switch`, or another part of this statement.",
                               "Use it before or after that, or use a copy.", ref c.vars[v].name, c.loans[i].at);
        return;
    }
    if (access == "move") {
        if (c.in_contract) {
            messages.report(mut ref c.errors, at, "contract-changes", "A contract cannot take a value away.",
                            "Lend it with `ref`.", ref c.vars[v].name);
        }
        c.vars[v].moved = at;
        c.vars[v].ever_moved = at;
    }
}

// ---- Resolving and comparing types ----

// From here on, function `of` is looked at, and these are its types and the functions that it is given.
public void useTypeParams(ref syntax.Tree p, mut ref Checker c, int of) {
    c.type_params = Map {};
    c.function_params = Map {};
    mut int f = of;
    if (p.decls[of].kind == "parameter") { f = p.decls[of].parent; }
    for (ref syntax.Param param : p.decls[f].params) {
        if (param.decl >= 0) { put(mut ref c.function_params, copy(ref param.name), param.decl); }
    }
    for (int i = 0; i < p.decls[f].type_params.length; i++) {
        mut int key = 0;
        if (p.decls[f].type_params[i].key) { key = 1; }
        int type = typing.makeType(mut ref c.types, "any", f, i, key);
        put(mut ref c.type_params, copy(ref p.decls[f].type_params[i].name), type);
    }
}

public void badKey(ref syntax.Tree p, mut ref Checker c, long at, int type) {
    mut String fix = "Use `int`, `long`, `byte`, `boolean` or `String`.";
    if (c.types.rows[type].kind == "any") { fix = "Write `<key T>` after the name of the function."; }
    messages.reportTypes(mut ref c.errors, at, "bad-key-type", "This type cannot be the key of a map.", ref fix, "",
                         typing.typeName(ref p, ref c.types, type));
}

// The number of a type written in the source, or 0 after reporting why there is none.
public int resolve(ref syntax.Tree p, mut ref Checker c, int node) {
    if (node < 0) { return 0; }
    if (c.types.written[node] > 0) { return c.types.written[node]; }
    int id = resolveNew(ref p, mut ref c, node);
    c.types.written[node] = id;
    return id;
}

int resolveNew(ref syntax.Tree p, mut ref Checker c, int node) {
    String name = copy(ref p.types[node].name);
    String prefix = copy(ref p.types[node].prefix);
    long at = p.types[node].at;
    mut String plain = "";
    if (prefix == "") { plain = copy(ref name); }
    switch (ref plain) {
        case "int" -> { return 1; }
        case "long" -> { return 2; }
        case "double" -> { return 3; }
        case "byte" -> { return 4; }
        case "boolean" -> { return 5; }
        case "void" -> { return 6; }
        case "String" -> { return 7; }
        default -> { }
    }
    if (c.types.rows.length > 5000) {
        messages.report(mut ref c.errors, at, "too-many-types", "This program has too many types.", "", "");
        return 0;
    }
    if (p.types[node].first >= 0) {
        int a = resolve(ref p, mut ref c, p.types[node].first);
        int b = resolve(ref p, mut ref c, p.types[node].second);
        boolean two = p.types[node].second >= 0;
        if (a == 0 || (two && b == 0)) { return 0; }
        if (two && !typing.isKey(ref c.types, a)) {
            badKey(ref p, mut ref c, p.types[p.types[node].first].at, a);
            return 0;
        }
        return typing.makeType(mut ref c.types, name, -1, a, b);
    }
    if (prefix == "" && has(ref c.type_params, ref name)) { return orElse(get(ref c.type_params, ref name), 0); }
    if (fileMeant(ref c, at, ref prefix) < 0) { return 0; }
    int d = lookUp(ref c, ref c.structs, at, ref prefix, ref name);
    if (d >= 0) {
        checkPublic(ref p, mut ref c.errors, at, ref prefix, d);
        return typing.makeType(mut ref c.types, "struct", d, 0, 0);
    }
    int d2 = lookUp(ref c, ref c.enums, at, ref prefix, ref name);
    if (d2 >= 0) {
        checkPublic(ref p, mut ref c.errors, at, ref prefix, d2);
        return typing.makeType(mut ref c.types, "enum", d2, 0, 0);
    }
    messages.report(mut ref c.errors, at, "unknown-type", "There is no type with this name.",
                    "Declare it, or check the spelling.", ref name);
    mut List<String> names = [];
    if (prefix == "") { names = split("int long double byte boolean String List Map Option Result", " "); }
    for (String other : visible(ref p, ref c, "struct", at, ref prefix)) { add(mut ref names, other); }
    for (String other : visible(ref p, ref c, "enum", at, ref prefix)) { add(mut ref names, other); }
    if (prefix == "") {
        for (String other : keys(ref c.type_params)) { add(mut ref names, other); }
    }
    messages.suggest(mut ref c.errors, at, ref name, ref names);
    return 0;
}

String mismatchFix(ref typing.Types t, int want, int found) {
    if (typing.isNumber(want) && typing.isNumber(found)) {
        if (want == 1) { return "Convert it with `toInt(...)`."; }
        if (want == 2) { return "Convert it with `toLong(...)`."; }
        if (want == 3) { return "Convert it with `toDouble(...)`."; }
        return "Convert it with `toByte(...)`.";
    }
    if (want == 7 && typing.isCopied(found)) { return "Convert it with `toString(...)`."; }
    if (typing.isNumber(want) && found == 7) { return "Convert it with `parseInt(...)` or similar."; }
    if (t.rows[found].kind == "Option" && t.rows[found].a == want) {
        return "Take the value out with `orElse`, `orStop`, `orFail` or a `switch`.";
    }
    if (t.rows[found].kind == "Result" && t.rows[found].a == want) {
        return "Take the value out with `?` or a `switch`.";
    }
    if (t.rows[want].kind == "Option" && t.rows[want].a == found) { return "Write `Some(...)`."; }
    if (t.rows[want].kind == "Result" && t.rows[want].a == found) { return "Write `Ok(...)`."; }
    return "";
}

public void mismatch(ref syntax.Tree p, mut ref Checker c, long at, int want, int found) {
    messages.reportTypes(mut ref c.errors, at, "type-mismatch", "This value has the wrong type.",
                         mismatchFix(ref c.types, want, found), typing.typeName(ref p, ref c.types, want),
                         typing.typeName(ref p, ref c.types, found));
}

public void wrongType(ref syntax.Tree p, mut ref Checker c, long at, int want, ref String found) {
    messages.reportTypes(mut ref c.errors, at, "type-mismatch", "This value has the wrong type.", "",
                         typing.typeName(ref p, ref c.types, want), ref found);
}

boolean widens(int from, int to) {
    return (from == 4 && (to == 1 || to == 2 || to == 3)) || (from == 1 && (to == 2 || to == 3));
}

// Makes the value of `e` fit the wanted type, or reports why it does not.
public void fit(ref syntax.Tree p, mut ref Checker c, int e, int want) {
    int type = c.expr_type[e];
    if (type == 0 || want == 0 || type == want) { return; }
    if (typing.isNumber(want)) {
        switch (typing.wholeLiteral(ref p, e)) {
            case Some(digits) -> {
                if (typing.literalFits(ref digits, want)) {
                    c.expr_type[e] = want;
                } else {
                    messages.reportTypes(mut ref c.errors, p.exprs[e].at, "does-not-fit",
                                         "This number is out of range for its type.", "",
                                         typing.typeName(ref p, ref c.types, want), ref digits);
                }
                return;
            }
            case None -> { }
        }
    }
    if (widens(type, want)) { c.expr_to[e] = want; } else { mismatch(ref p, mut ref c, p.exprs[e].at, want, type); }
}

public int valueType(ref Checker c, int e) {
    if (c.expr_to[e] > 0) { return c.expr_to[e]; }
    return c.expr_type[e];
}
