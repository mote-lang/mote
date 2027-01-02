// Turns tokens into a tree, following the grammar in docs/SYNTAX.md.

import messages;
import lexer;
import library;
import syntax;

// ---- Parser: turns tokens into a tree, following the grammar in docs/SYNTAX.md ----
// There are two kinds of error. `complain` records one and goes on, when the meaning is clear anyway.
// `fail` records one and returns `Fail`, which `?` passes up to the start of the statement or
// declaration. That is then skipped, so that later mistakes are still found.

public struct Parser {
    List<lexer.Token> tokens;
    int i;
    Map<String, boolean> imports;       // the names of the modules that this file can use
    Map<String, String> words;
    syntax.Tree tree;
    messages.Errors errors;
    int nest;                   // brackets, blocks and prefixes inside each other
    int loops;                  // loops around this point in the function
    boolean in_switch;          // a `switch` is nearer than any loop
    boolean no_struct;          // in a contract, `Name {` starts the function's body
    List<syntax.Name> counters;        // of the loops around this point
    List<syntax.Param> functions;       // the ones that the current function is given
}

boolean next(ref Parser p, ref String kind) { return p.tokens[p.i].kind == kind; }

String peek(ref Parser p, int n) {
    if (p.i + n < p.tokens.length) { return copy(ref p.tokens[p.i + n].kind); }
    return "end";
}

boolean nextWord(ref Parser p, ref String word) {
    return next(ref p, "name") && p.tokens[p.i].text == word;
}

// Moves on, and returns the number of the token that was passed.
int take(mut ref Parser p) {
    int token = p.i;
    if (!next(ref p, "end")) { p.i += 1; }
    return token;
}

boolean accept(mut ref Parser p, ref String kind) {
    if (!next(ref p, ref kind)) { return false; }
    take(mut ref p);
    return true;
}

long here(ref Parser p) { return p.tokens[p.i].at; }

boolean isKind(ref Parser p, ref String kind, ref String group) {
    return orElse(get(ref p.words, ref kind), "") == group;
}
boolean isPlainType(ref Parser p, ref String kind) { return isKind(ref p, ref kind, "plain type"); }

void complainAt(mut ref Parser p, int token, ref String code, ref String message, ref String fix) {
    messages.report(mut ref p.errors, p.tokens[token].at, ref code, ref message, ref fix, ref p.tokens[token].text);
}

void complain(mut ref Parser p, ref String code, ref String message, ref String fix) {
    complainAt(mut ref p, p.i, ref code, ref message, ref fix);
}

Result<void> fail(mut ref Parser p, ref String code, ref String message, ref String fix) {
    complain(mut ref p, ref code, ref message, ref fix);
    return Fail("");
}

Result<void> enter(mut ref Parser p) {
    p.nest += 1;
    if (p.nest > 200) {
        fail(mut ref p, "too-deep", "This is nested too deeply.", "Split it into smaller functions.")?;
    }
    return Ok();
}

// Fails with the Mote form of a habit from another language, if the next token is one.
Result<void> failIfHabit(mut ref Parser p) {
    String k = peek(ref p, 0);
    if (k == "class" || k == "interface" || k == "this") {
        fail(mut ref p, "habit-class", "There are no classes, interfaces or `this`.",
             "Use a `struct` for the data and plain functions for the rest.")?;
    }
    if (k == "static" || k == "private") {
        fail(mut ref p, "habit-modifier", "There is no `static` or `private`.",
             "Remove the word. Only what is marked `public` can be used by other files.")?;
    }
    if (k == "public") {
        fail(mut ref p, "habit-modifier", "Only a whole function, struct or enum can be `public`.",
             "Remove the word here.")?;
    }
    if (k == "import") {
        fail(mut ref p, "late-import", "Imports come first in a file.", "Move it to the top.")?;
    }
    if (k == "new") {
        fail(mut ref p, "habit-new", "There is no `new`.",
             "Write `Item { name: \"pen\", ... }`, `Map {}` or `[]`.")?;
    }
    if (k == "null") {
        fail(mut ref p, "habit-null", "There is no `null`.",
             "Use `None`, with a type such as `Option<int>`.")?;
    }
    if (k == "try" || k == "catch" || k == "throw") {
        fail(mut ref p, "habit-exception", "There are no exceptions.",
             "Return a `Result`: `Fail(\"message\")`, or `?` to pass a failure on.")?;
    }
    if (k == "var" || k == "let" || k == "const") {
        fail(mut ref p, "habit-var", "A variable is declared with its type.",
             "Write `int x = 5;`, or `mut int x = 5;` if it changes.")?;
    }
    if (k == "function" || k == "fn") {
        fail(mut ref p, "habit-function", "A function is declared with the type it returns.",
             "Write `int name(int x) { ... }`, outside any other function.")?;
    }
    if (isKind(ref p, ref k, "reserved")) {
        fail(mut ref p, "not-supported", "This word is reserved, but does nothing yet.", "")?;
    }
    if (k == "===" || k == "!==") {
        fail(mut ref p, "habit-triple-equals", "There is no `===` or `!==`.", "Write `==` or `!=`.")?;
    }
    if (k == "??") {
        fail(mut ref p, "habit-unwrap", "There is no `??`.", "Write `orElse(option, value)`.")?;
    }
    if (k == "::") {
        fail(mut ref p, "habit-path", "There is no `::`.", "Write `Payment.Card(...)`.")?;
    }
    if (k == "=>") {
        fail(mut ref p, "habit-lambda", "There is no `=>`, and every function has a name.",
             "Declare a function and pass its name. A `case` is written with `->`.")?;
    }
    if (k == "..") {
        fail(mut ref p, "habit-range", "There are no ranges.", "Write `for (int i = 0; i < n; i++)`.")?;
    }
    return Ok();
}

Result<int> expect(mut ref Parser p, ref String kind, ref String message, ref String fix) {
    if (!next(ref p, ref kind)) {
        failIfHabit(mut ref p)?;
        fail(mut ref p, "unexpected", ref message, ref fix)?;
    }
    return Ok(take(mut ref p));
}

Result<void> failIfCast(mut ref Parser p) {
    if (nextWord(ref p, "as")) {
        fail(mut ref p, "habit-cast", "There is no `as`.", "Write `toInt(x)`, `toLong(x)` or similar.")?;
    }
    return Ok();
}

// A missing `;` at the end of a line is clear enough to go on.
Result<void> expectSemi(mut ref Parser p) {
    if (accept(mut ref p, ";")) { return Ok(); }
    boolean new_line = p.i > 0 && messages.lineOf(p.tokens[p.i - 1].at) < messages.lineOf(here(ref p));
    if (new_line || next(ref p, "}")) {
        complainAt(mut ref p, p.i - 1, "missing-semicolon", "A `;` is missing after this.", "Add `;`.");
        return Ok();
    }
    failIfCast(mut ref p)?;
    if (next(ref p, ",")) {
        fail(mut ref p, "one-variable", "Each statement declares or changes one variable.",
             "Write a separate statement for each.")?;
    }
    if (next(ref p, "=")) {
        fail(mut ref p, "assignment-in-expression", "An assignment is a statement, not a value.",
             "Write it as its own statement, or use `==` to compare.")?;
    }
    expect(mut ref p, ";", "A `;` was expected here.", "")?;
    return Ok();
}

Result<void> expectClose(mut ref Parser p) {
    if (next(ref p, "=")) {
        fail(mut ref p, "assignment-in-expression", "An assignment is a statement, not a value.",
             "Use `==` to compare.")?;
    }
    failIfCast(mut ref p)?;
    expect(mut ref p, ")", "A `)` was expected here.", "")?;
    return Ok();
}

// Returns the number of the token.
Result<int> expectName(mut ref Parser p, ref String what) {
    if (next(ref p, "name")) { return Ok(take(mut ref p)); }
    if (next(ref p, "type name")) {
        complain(mut ref p, "name-capital",
                 "Names of functions, variables and fields start with a small letter.",
                 "Write it with a small first letter.");
        return Ok(take(mut ref p));
    }
    String k = peek(ref p, 0);
    if (isPlainType(ref p, ref k) || isKind(ref p, ref k, "keyword") || isKind(ref p, ref k, "reserved")) {
        fail(mut ref p, "reserved-name", "This word belongs to the language and cannot be a name.",
             "Choose another name.")?;
    }
    fail(mut ref p, "unexpected", ref what, "")?;
    return Fail("");
}

boolean isBuiltinType(ref String s) {
    return s == "String" || s == "List" || s == "Map" || s == "Option" || s == "Result";
}
public boolean isBuiltinCase(ref String s) { return s == "Some" || s == "None" || s == "Ok" || s == "Fail"; }

Result<int> expectTypeName(mut ref Parser p) {
    if (next(ref p, "name")) {
        complain(mut ref p, "name-small", "Names of types and cases start with a capital letter.",
                 "Write it with a capital first letter.");
        return Ok(take(mut ref p));
    }
    int token = expect(mut ref p, "type name", "A name starting with a capital letter was expected here.", "")?;
    if (isBuiltinType(ref p.tokens[token].text) || isBuiltinCase(ref p.tokens[token].text)) {
        complainAt(mut ref p, token, "reserved-name", "This name is built in and cannot be declared again.",
                   "Choose another name.");
    }
    return Ok(token);
}

// ---- Borrow marks ----

String parseMark(mut ref Parser p) {
    int first = p.i;
    boolean mut_first = accept(mut ref p, "mut");
    boolean is_ref = next(ref p, "ref");
    boolean is_amp = next(ref p, "&");
    if (!is_ref && !is_amp) {
        if (mut_first) { return "mut"; }
        return "";
    }
    take(mut ref p);
    boolean mut_after = !mut_first && accept(mut ref p, "mut");
    if (is_amp || mut_after) {
        complainAt(mut ref p, first, "borrow-spelling", "A borrow is not written like this.",
                   "Write `ref` to read, or `mut ref` to change.");
    }
    if (mut_first || mut_after) { return "mut ref"; }
    return "ref";
}

// ---- Types ----

// The Mote name of a type from another language.
Option<String> rightType(ref Parser p, int token) {
    if (p.tokens[token].kind != "name" && p.tokens[token].kind != "type name") { return None; }
    switch (ref p.tokens[token].text) {
        case "string" -> { return Some("String"); }
        case "str" -> { return Some("String"); }
        case "char" -> { return Some("String"); }
        case "bool" -> { return Some("boolean"); }
        case "float" -> { return Some("double"); }
        case "number" -> { return Some("double"); }
        case "i32" -> { return Some("int"); }
        case "i64" -> { return Some("long"); }
        case "f64" -> { return Some("double"); }
        case "u8" -> { return Some("byte"); }
        case "usize" -> { return Some("int"); }
        case "short" -> { return Some("int"); }
        case "Integer" -> { return Some("int"); }
        case "Long" -> { return Some("long"); }
        case "Double" -> { return Some("double"); }
        case "Boolean" -> { return Some("boolean"); }
        case "Byte" -> { return Some("byte"); }
        case "Vec" -> { return Some("List"); }
        case "Array" -> { return Some("List"); }
        case "ArrayList" -> { return Some("List"); }
        case "HashMap" -> { return Some("Map"); }
        case "LinkedHashMap" -> { return Some("Map"); }
        case "Optional" -> { return Some("Option"); }
        default -> { return None; }
    }
}

boolean isWrongType(ref Parser p, int token) {
    switch (rightType(ref p, token)) {
        case Some(name) -> { return true; }
        case None -> { return false; }
    }
}

String rightTypeFix(ref String wrong, ref String right) {
    if (wrong == "char") { return "Write `String`: one character is also text."; }
    if (wrong == "number") { return "Write `int`, `long` or `double`."; }
    return "Write `" + right + "`.";
}

Result<int> parseType(mut ref Parser p, boolean void_allowed) {
    enter(mut ref p)?;
    int token = p.i;
    long at = here(ref p);
    mut String name = copy(ref p.tokens[token].text);
    String kind = peek(ref p, 0);
    if (kind == "name" && peek(ref p, 1) == ".") { return parseModuleType(mut ref p); }
    boolean generic_array = name == "Array" && peek(ref p, 1) != "<";
    if (isPlainType(ref p, ref kind)) {
        take(mut ref p);
    } else if (kind == "void") {
        if (!void_allowed) {
            fail(mut ref p, "bad-void",
                 "`void` is only for functions that return nothing, and `Result<void>`.", "")?;
        }
        take(mut ref p);
    } else if (isWrongType(ref p, token) && !generic_array) {
        String right = orElse(rightType(ref p, token), "");
        complain(mut ref p, "habit-type-name", "This type has another name in Mote.",
                 rightTypeFix(ref name, ref right));
        name = right;
        take(mut ref p);
    } else if (kind == "type name") {
        take(mut ref p);
    } else {
        failIfHabit(mut ref p)?;
        fail(mut ref p, "expected-type", "A type was expected here.",
             "The type comes before the name: `int count`.")?;
    }
    mut int wanted = 0;
    if (name == "List" || name == "Option" || name == "Result") { wanted = 1; }
    if (name == "Map") { wanted = 2; }
    if (wanted == 0 && next(ref p, "<")) {
        fail(mut ref p, "bad-type-arguments", "This type does not take other types.",
             "Only `List`, `Map`, `Option` and `Result` do.")?;
    }
    mut int first = -1;
    mut int second = -1;
    if (wanted > 0) {
        expect(mut ref p, "<", "This type needs the type of its values.", "For example: `List<int>`.")?;
        first = parseType(mut ref p, name == "Result")?;
        if (wanted == 2) {
            expect(mut ref p, ",", "`Map` needs two types.", "For example: `Map<String, int>`.")?;
            second = parseType(mut ref p, false)?;
        }
        if (next(ref p, ",") && name == "Result") {
            fail(mut ref p, "habit-error-type", "`Result` has one type. A failure is always a message.",
                 "Write `Result<int>`.")?;
        }
        expect(mut ref p, ">", "A `>` was expected here.", "")?;
    }
    if (next(ref p, "[")) {
        fail(mut ref p, "habit-array", "There are no arrays.", "Write `List<int>`.")?;
    }
    p.nest -= 1;
    return Ok(addType(mut ref p, name, at, first, second));
}

int addType(mut ref Parser p, String name, long at, int first, int second) {
    add(mut ref p.tree.types, syntax.TypeNode { prefix: "", name: name, at: at, first: first, second: second });
    return p.tree.types.length - 1;
}

// Passes the name of a module and the `.` after it.
String parseModule(mut ref Parser p) {
    int prefix = take(mut ref p);
    String name = copy(ref p.tokens[prefix].text);
    if (!has(ref p.imports, ref name)) {
        complainAt(mut ref p, prefix, "unknown-module", "No module with this name is imported here.",
                   "Import it at the top of the file: `import shop/prices;` makes `prices` known.");
    }
    take(mut ref p);
    return name;
}

Result<int> parseModuleType(mut ref Parser p) {
    String prefix = parseModule(mut ref p);
    int token = expect(mut ref p, "type name", "The name of a type was expected here.", "")?;
    if (next(ref p, "<")) {
        fail(mut ref p, "bad-type-arguments", "This type does not take other types.",
             "Only `List`, `Map`, `Option` and `Result` do.")?;
    }
    if (next(ref p, "[")) {
        fail(mut ref p, "habit-array", "There are no arrays.", "Write `List<prices.Item>`.")?;
    }
    p.nest -= 1;
    int type = addType(mut ref p, copy(ref p.tokens[token].text), p.tokens[token].at, -1, -1);
    p.tree.types[type].prefix = prefix;
    return Ok(type);
}

// Does a declaration such as `int x` or `List<int> x` start here?
boolean atDeclaration(ref Parser p) {
    String kind = peek(ref p, 0);
    String after = peek(ref p, 1);
    if (isPlainType(ref p, ref kind)) { return after != "("; }
    if (kind == "type name") { return after == "name" || after == "<" || after == "type name"; }
    if (kind == "name" && after == "." && peek(ref p, 2) == "type name") {
        String third = peek(ref p, 3);
        return third == "name" || third == "type name" || third == "[";
    }
    return kind == "name" && (after == "name" || after == "type name" || (after == "[" && isWrongType(ref p, p.i)));
}

// ---- Expressions ----

Result<int> makeExpr(mut ref Parser p, String kind, int token, int left, int right) {
    mut int depth = 0;
    if (left >= 0) { depth = p.tree.exprs[left].depth + 1; }
    if (right >= 0 && p.tree.exprs[right].depth >= depth) { depth = p.tree.exprs[right].depth + 1; }
    if (depth > 1000) {
        fail(mut ref p, "too-deep", "This expression has too many parts.", "Split it with variables.")?;
    }
    add(mut ref p.tree.exprs, syntax.Expr {
        kind: kind, op: copy(ref p.tokens[token].kind), at: p.tokens[token].at,
        text: copy(ref p.tokens[token].text), prefix: "", owner: "", left: left, right: right, items: [], depth: depth,
        callee: -1
    });
    return Ok(p.tree.exprs.length - 1);
}

// `target` is about to be changed, which is an error if it is the counter of a loop around it.
void checkCounter(mut ref Parser p, int target) {
    if (p.tree.exprs[target].kind != "name") { return; }
    for (int i = p.counters.length - 1; i >= 0; i--) {
        if (p.counters[i].text == p.tree.exprs[target].text) {
            messages.reportRelated(mut ref p.errors, p.tree.exprs[target].at, "counter-changed",
                                   "Only the header of the loop can change its counter.",
                                   "Use `while` if the counter must change in the body.",
                                   ref p.tree.exprs[target].text, p.counters[i].at);
        }
    }
}

// Reads items up to and including `close`. Marks are allowed only in a call.
Result<void> parseItems(mut ref Parser p, int owner, ref String close, boolean marks, boolean named) {
    boolean no_struct = p.no_struct;
    p.no_struct = false;
    while (!next(ref p, ref close)) {
        long at = here(ref p);
        mut String name = "";
        if (named) {
            int token = expectName(mut ref p, "The name of a field was expected here.")?;
            name = copy(ref p.tokens[token].text);
            mut boolean repeated = false;
            for (ref syntax.Item old : p.tree.exprs[owner].items) {
                if (old.name == name) { repeated = true; }
            }
            if (repeated) {
                complainAt(mut ref p, token, "repeated-field", "This field already has a value.", "");
            }
            if (!next(ref p, ":")) {
                fail(mut ref p, "unexpected", "A `:` and a value were expected after the field's name.",
                     "Write `name: value` for every field.")?;
            }
            take(mut ref p);
        }
        int first = p.i;
        String mark = parseMark(mut ref p);
        if (mark == "mut") {
            fail(mut ref p, "borrow-spelling", "`mut` alone has no meaning here.",
                 "Write `mut ref` to lend a variable to be changed.")?;
        }
        if (!marks && mark != "") {
            complainAt(mut ref p, first, "stored-borrow", "A borrow cannot be stored.",
                       "Give the value away, or use `copy(ref ...)`.");
        }
        int value = parseExpr(mut ref p)?;
        if (p.tree.exprs[value].depth >= p.tree.exprs[owner].depth) {
            p.tree.exprs[owner].depth = p.tree.exprs[value].depth + 1;
        }
        if (mark == "mut ref") { checkCounter(mut ref p, value); }
        add(mut ref p.tree.exprs[owner].items, syntax.Item { mark: mark, at: at, name: name, value: value });
        if (next(ref p, ref close)) { break; }
        if (next(ref p, "=") || next(ref p, ")")) { expectClose(mut ref p)?; }
        expect(mut ref p, ",", "A `,` or the end of this list was expected here.", "")?;
        if (next(ref p, ref close)) {
            complainAt(mut ref p, p.i - 1, "trailing-comma", "There is no `,` after the last one.",
                       "Remove this `,`.");
        }
    }
    take(mut ref p);
    p.no_struct = no_struct;
    return Ok();
}

Result<int> parseCall(mut ref Parser p, int name) {
    int e = makeExpr(mut ref p, "call", name, -1, -1)?;
    expect(mut ref p, "(", "A `(` was expected here.", "")?;
    for (ref syntax.Param f : p.functions) {
        if (f.name == p.tree.exprs[e].text) { p.tree.exprs[e].callee = f.decl; }
    }
    parseItems(mut ref p, e, ")", true, false)?;
    add(mut ref p.tree.calls, e);
    return Ok(e);
}

// A call never says which types it is for: the arguments do.
Result<void> failIfTypedCall(mut ref Parser p) {
    String k = peek(ref p, 1);
    String after = peek(ref p, 2);
    if (next(ref p, "<") && (isPlainType(ref p, ref k) || k == "type name") && (after == ">" || after == "<")) {
        fail(mut ref p, "habit-type-arguments", "A call is written without types. The compiler finds them.",
             "Write `first(ref items)`.")?;
    }
    return Ok();
}

Result<int> parseTypeNameExpr(mut ref Parser p) {
    mut int name = take(mut ref p);
    if (next(ref p, "<") && (isBuiltinType(ref p.tokens[name].text) || isWrongType(ref p, name))) {
        fail(mut ref p, "habit-type-arguments", "The types are written only in the declaration.",
             "Write `Map {}`, or `[]` for a list.")?;
    }
    if (next(ref p, "{") && !p.no_struct) {
        take(mut ref p);
        int e = makeExpr(mut ref p, "struct", name, -1, -1)?;
        parseItems(mut ref p, e, "}", false, true)?;
        return Ok(e);
    }
    mut String owner = "";
    if (accept(mut ref p, ".")) {
        if (next(ref p, "name")) {
            fail(mut ref p, "habit-method", "A type has no functions of its own.",
                 "Call a plain function: `name(...)`.")?;
        }
        owner = copy(ref p.tokens[name].text);
        name = expect(mut ref p, "type name", "The name of a case was expected here.", "")?;
    }
    int e = makeExpr(mut ref p, "case", name, -1, -1)?;
    p.tree.exprs[e].owner = owner;
    if (accept(mut ref p, "(")) { parseItems(mut ref p, e, ")", false, false)?; }
    return Ok(e);
}

// `prices.total(...)`, `prices.Item { ... }` or `prices.Color.Red`.
Result<int> parseModuleExpr(mut ref Parser p) {
    String prefix = parseModule(mut ref p);
    mut int e = -1;
    if (next(ref p, "type name")) {
        e = parseTypeNameExpr(mut ref p)?;
    } else {
        int name = expectName(mut ref p, "A function or a type of the module was expected here.")?;
        failIfTypedCall(mut ref p)?;
        if (next(ref p, ",") || next(ref p, ")")) {     // it may be given to a function
            e = makeExpr(mut ref p, "name", name, -1, -1)?;
            p.tree.exprs[e].prefix = prefix;
            return Ok(e);
        }
        if (!next(ref p, "(")) {
            fail(mut ref p, "unexpected", "A module has only functions and types, so a `(` was expected here.",
                 "Write `prices.total(...)`.")?;
        }
        e = parseCall(mut ref p, name)?;
    }
    p.tree.exprs[e].prefix = prefix;
    p.tree.exprs[e].callee = -1;
    return Ok(e);
}

Result<int> parsePrimary(mut ref Parser p) {
    int t = p.i;
    String k = peek(ref p, 0);
    if (k == "name" && peek(ref p, 1) == "." && (has(ref p.imports, ref p.tokens[t].text)
                                                 || peek(ref p, 2) == "type name")) {
        return parseModuleExpr(mut ref p);
    }
    if (k == "name") {
        take(mut ref p);
        if (next(ref p, "(")) { return parseCall(mut ref p, t); }
        if (next(ref p, "=>")) { failIfHabit(mut ref p)?; }
        failIfTypedCall(mut ref p)?;
        return makeExpr(mut ref p, "name", t, -1, -1);
    }
    if (k == "whole number" || k == "number" || k == "text" || k == "true" || k == "false") {
        take(mut ref p);
        return makeExpr(mut ref p, "literal", t, -1, -1);
    }
    if (k == "type name") { return parseTypeNameExpr(mut ref p); }
    if (k == "[") {
        take(mut ref p);
        int e = makeExpr(mut ref p, "list", t, -1, -1)?;
        parseItems(mut ref p, e, "]", false, false)?;
        return Ok(e);
    }
    if (k == "(") {
        take(mut ref p);
        if (isPlainType(ref p, peek(ref p, 0)) && peek(ref p, 1) == ")") {
            fail(mut ref p, "habit-cast", "A conversion is a function.",
                 "Write `toInt(x)`, `toLong(x)`, `toDouble(x)` or `toByte(x)`.")?;
        }
        boolean no_struct = p.no_struct;
        p.no_struct = false;
        int e = parseExpr(mut ref p)?;
        p.no_struct = no_struct;
        expectClose(mut ref p)?;
        return Ok(e);
    }
    if (isPlainType(ref p, ref k)) {
        fail(mut ref p, "habit-cast", "A type is not a value.",
             "To convert, write `toInt(x)`, `toLong(x)`, `toDouble(x)` or `toByte(x)`.")?;
    }
    if (k == "switch" || k == "if") {
        fail(mut ref p, "statement-as-value", "`if` and `switch` are statements, not values.",
             "Give a variable its value in each branch, or `return` from each.")?;
    }
    if (k == "ref" || k == "mut" || k == "&") {
        fail(mut ref p, "stored-borrow", "A borrow exists only in a call, a loop or a `switch`.",
             "Use the value directly, or `copy(ref ...)`.")?;
    }
    if (k == "++" || k == "--") {
        fail(mut ref p, "habit-increment", "`++` and `--` are allowed only in the header of a counting loop.",
             "Write `x += 1;` as its own statement.")?;
    }
    if (k == "*") {
        fail(mut ref p, "habit-dereference", "A borrowed value is used like any other.", "Remove the `*`.")?;
    }
    failIfHabit(mut ref p)?;
    fail(mut ref p, "unexpected", "A value was expected here.", "")?;
    return Fail("");
}

boolean startsTernary(ref String k) {
    return k == "name" || k == "type name" || k == "whole number" || k == "number" || k == "text"
        || k == "true" || k == "false" || k == "(";
}

Result<int> parsePostfix(mut ref Parser p) {
    mut int e = parsePrimary(mut ref p)?;
    while (true) {
        String k = peek(ref p, 0);
        if (k == ".") {
            take(mut ref p);
            int name = expectName(mut ref p, "The name of a field was expected here.")?;
            if (next(ref p, "(")) {
                String fix = "Call `add(mut ref items, x)`, not `items.add(x)`. "
                    + "A function of another file needs an `import`.";
                complainAt(mut ref p, name, "habit-method", "There are no methods. A dot only reads a field.",
                           library.fixFor(ref p.tokens[name].text, ref fix));
                take(mut ref p);
                // Not added to the list of calls, because it is already wrong.
                e = makeExpr(mut ref p, "call", name, e, -1)?;
                parseItems(mut ref p, e, ")", true, false)?;
            } else {
                e = makeExpr(mut ref p, "field", name, e, -1)?;
            }
        } else if (k == "[") {
            int t = take(mut ref p);
            boolean no_struct = p.no_struct;
            p.no_struct = false;
            int index = parseExpr(mut ref p)?;
            p.no_struct = no_struct;
            expect(mut ref p, "]", "A `]` was expected here.", "For part of a text, use `slice`.")?;
            e = makeExpr(mut ref p, "index", t, e, index)?;
        } else if (k == "?") {
            if (startsTernary(peek(ref p, 1))) {
                fail(mut ref p, "habit-ternary", "There is no `a ? b : c`.", "Use `if` and `else`.")?;
            }
            int t = take(mut ref p);
            e = makeExpr(mut ref p, "try", t, e, -1)?;
        } else if (k == "!") {
            fail(mut ref p, "habit-unwrap", "There is no `!` after a value.",
                 "Write `orStop(option, \"why it must exist\")`.")?;
        } else if (k == "++" || k == "--") {
            complain(mut ref p, "habit-increment",
                     "`++` and `--` are allowed only in the header of a counting loop.",
                     "Write `x += 1;` as its own statement.");
            take(mut ref p);
        } else {
            return Ok(e);
        }
    }
}

Result<int> parseUnary(mut ref Parser p) {
    if (!next(ref p, "-") && !next(ref p, "!") && !next(ref p, "~")) { return parsePostfix(mut ref p); }
    enter(mut ref p)?;
    int t = take(mut ref p);
    int inner = parseUnary(mut ref p)?;
    int e = makeExpr(mut ref p, "unary", t, inner, -1)?;
    p.nest -= 1;
    return Ok(e);
}

// Do two tokens stand directly after each other, such as the two halves of `>>`?
boolean joined(ref Parser p, int first, ref String one, ref String two) {
    return first + 1 < p.tokens.length && p.tokens[first].kind == one && p.tokens[first + 1].kind == two
        && p.tokens[first].at + 1 == p.tokens[first + 1].at;
}

// How tightly the operator that comes next binds, or -1. Only comparisons cannot be chained. `a & 1 == 0` compares
// `a & 1`, as most people expect, and not as in C.
int nextLevel(ref Parser p) {
    if (joined(ref p, p.i, ">", ">=")) { return -1; }        // `>>=` is a statement
    if (joined(ref p, p.i, ">", ">")) { return 6; }
    switch (ref p.tokens[p.i].kind) {
        case "||" -> { return 0; }
        case "&&" -> { return 1; }
        case "==" -> { return 2; }
        case "!=" -> { return 2; }
        case "<" -> { return 2; }
        case "<=" -> { return 2; }
        case ">" -> { return 2; }
        case ">=" -> { return 2; }
        case "|" -> { return 3; }
        case "^" -> { return 4; }
        case "&" -> { return 5; }
        case "<<" -> { return 6; }
        case "+" -> { return 7; }
        case "-" -> { return 7; }
        case "*" -> { return 8; }
        case "/" -> { return 8; }
        case "%" -> { return 8; }
        default -> { return -1; }
    }
}

// Reads a value and all operators after it that bind at least as tightly as `least`.
Result<int> parseLevel(mut ref Parser p, int least) {
    mut int e = parseUnary(mut ref p)?;
    while (true) {
        int level = nextLevel(ref p);
        if (level < least) { return Ok(e); }
        int op = take(mut ref p);
        boolean right_shift = level == 6 && p.tokens[op].kind == ">";
        if (right_shift) {
            if (joined(ref p, p.i, ">", ">")) {
                fail(mut ref p, "bad-operator", "There is no `>>>`.",
                     "Write `>>`, which keeps the sign. For an `int` without its sign: `(x & 0xFFFFFFFF) >> n`, which is a `long`.")?;
            }
            take(mut ref p);
        }
        int right = parseLevel(mut ref p, level + 1)?;
        e = makeExpr(mut ref p, "binary", op, e, right)?;
        if (right_shift) { p.tree.exprs[e].op = ">>"; }
        if (level == 2 && nextLevel(ref p) == 2) {
            fail(mut ref p, "chained-comparison", "Comparisons cannot be chained.", "Write `a < b && b < c`.")?;
        }
    }
    return Ok(e);
}

Result<int> parseExpr(mut ref Parser p) {
    enter(mut ref p)?;
    int e = parseLevel(mut ref p, 0)?;
    String k = peek(ref p, 0);
    if (k == "===" || k == "!==" || k == "??") { failIfHabit(mut ref p)?; }
    p.nest -= 1;
    return Ok(e);
}

// ---- Statements ----

syntax.Stmt makeStmt(String kind, long at) {
    return syntax.Stmt {
        kind: kind, op: "", mark: "", at: at, type: -1, name: "", target: -1, value: -1, condition: -1,
        step: -1, body: [], arms: []
    };
}

syntax.Arm makeArm(String kind, long at) {
    return syntax.Arm { kind: kind, at: at, negative: false, text: "", names: [], condition: -1, body: [] };
}

Result<List<syntax.Stmt>> parseBody(mut ref Parser p) {
    if (!next(ref p, "{")) {
        fail(mut ref p, "missing-braces", "A block always has braces, even for one line.",
             "Write `{ ... }` around it.")?;
    }
    return parseBlock(mut ref p);
}

Result<int> parseCondition(mut ref Parser p) {
    expect(mut ref p, "(", "A condition is written in parentheses.", "Write `if (count > 0) { ... }`.")?;
    int e = parseExpr(mut ref p)?;
    expectClose(mut ref p)?;
    return Ok(e);
}

Result<syntax.Stmt> parseIf(mut ref Parser p) {
    mut syntax.Stmt s = makeStmt("if", here(ref p));
    while (true) {      // a loop, so that a long chain of `else if` does not nest
        mut syntax.Arm a = makeArm("if", here(ref p));
        take(mut ref p);
        a.condition = parseCondition(mut ref p)?;
        a.body = parseBody(mut ref p)?;
        add(mut ref s.arms, a);
        if (!accept(mut ref p, "else")) { return Ok(s); }
        if (!next(ref p, "if")) {
            mut syntax.Arm other = makeArm("else", here(ref p));
            other.body = parseBody(mut ref p)?;
            add(mut ref s.arms, other);
            return Ok(s);
        }
    }
}

Result<List<syntax.Stmt>> parseLoopBody(mut ref Parser p) {
    boolean in_switch = p.in_switch;
    p.in_switch = false;
    p.loops += 1;
    List<syntax.Stmt> body = parseBody(mut ref p)?;
    p.loops -= 1;
    p.in_switch = in_switch;
    return Ok(body);
}

Result<void> parseStep(mut ref Parser p, mut ref syntax.Stmt s) {
    String fix = "Write `i++`, `i--`, `i += 2` or `i -= 2`.";
    if (next(ref p, "++") || next(ref p, "--")) {
        fail(mut ref p, "bad-step", "`++` and `--` come after the counter.", ref fix)?;
    }
    int name = expect(mut ref p, "name", "The change to the counter was expected here.", ref fix)?;
    if (p.tokens[name].text != s.name) {
        complainAt(mut ref p, name, "bad-step", "The last part of the header must change the loop's counter.",
                   ref fix);
    }
    if (accept(mut ref p, "++")) {
        s.op = "+=";
    } else if (accept(mut ref p, "--")) {
        s.op = "-=";
    } else if (next(ref p, "+=") || next(ref p, "-=")) {
        s.op = peek(ref p, 0);
        take(mut ref p);
        s.step = parseExpr(mut ref p)?;
    } else {
        fail(mut ref p, "bad-step", "The counter cannot be changed like this.", ref fix)?;
    }
    return Ok();
}

Result<syntax.Stmt> parseFor(mut ref Parser p) {
    String forms = "Write `for (int i = 0; i < n; i++)`, or `for (int x : list)` to go through a list.";
    mut syntax.Stmt s = makeStmt("each", here(ref p));
    take(mut ref p);
    if (!next(ref p, "(")) {
        fail(mut ref p, "bad-for", "This is not one of the two kinds of `for`.", ref forms)?;
    }
    take(mut ref p);
    if (next(ref p, ";")) {
        fail(mut ref p, "bad-for", "All three parts of a counting loop are required.",
             "For a loop without an end, write `while (true)`.")?;
    }
    int first = p.i;
    s.mark = parseMark(mut ref p);
    if (next(ref p, "let") || next(ref p, "var") || next(ref p, "const")) {
        complain(mut ref p, "habit-var", "A variable is declared with its type.", ref forms);
        take(mut ref p);
        if (next(ref p, "name")) {      // `let i = 0`: go on as if the type were there
            s.type = addType(mut ref p, "int", here(ref p), -1, -1);
        }
    }
    if (s.type < 0) {
        if (next(ref p, "name") && peek(ref p, 1) != "name" && peek(ref p, 1) != ".") {
            fail(mut ref p, "bad-for", "The variable of a loop is declared with its type.", ref forms)?;
        }
        s.type = parseType(mut ref p, false)?;
    }
    int name = expectName(mut ref p, "The name of the loop's variable was expected here.")?;
    s.name = copy(ref p.tokens[name].text);

    if (accept(mut ref p, ":")) {
        if (next(ref p, "ref") || next(ref p, "mut") || next(ref p, "&")) {
            complain(mut ref p, "bad-for", "The mark goes before the item, not before the list.",
                     "Write `for (ref Item item : items)`.");
            parseMark(mut ref p);
        }
        if (s.mark == "mut") {
            complainAt(mut ref p, first, "borrow-spelling", "`mut` alone has no meaning here.",
                       "Write `mut ref` to change the items.");
        }
        s.value = parseExpr(mut ref p)?;
        if (next(ref p, "..")) { failIfHabit(mut ref p)?; }
        expectClose(mut ref p)?;
        s.body = parseLoopBody(mut ref p)?;
        return Ok(s);
    }
    if (nextWord(ref p, "of") || nextWord(ref p, "in")) {
        fail(mut ref p, "bad-for", "A loop through a list is written with `:`.", ref forms)?;
    }
    if (!next(ref p, "=")) {
        fail(mut ref p, "bad-for", "This is not one of the two kinds of `for`.", ref forms)?;
    }

    s.kind = "count";
    if (s.mark != "") {
        complainAt(mut ref p, first, "bad-counter", "The counter of a loop is written without a mark.",
                   "Write `for (int i = 0; i < n; i++)`.");
    }
    if (p.tree.types[s.type].name != "int" && p.tree.types[s.type].name != "long") {
        messages.report(mut ref p.errors, p.tree.types[s.type].at, "bad-counter",
                        "The counter of a loop is an `int` or a `long`.", "For other steps, use `while`.",
                        ref p.tree.types[s.type].name);
    }
    s.mark = "";
    take(mut ref p);
    s.value = parseExpr(mut ref p)?;
    expect(mut ref p, ";", "A `;` and the condition were expected here.", ref forms)?;
    if (next(ref p, ";")) {
        fail(mut ref p, "bad-for", "All three parts of a counting loop are required.",
             "For a loop without an end, write `while (true)`.")?;
    }
    s.condition = parseExpr(mut ref p)?;
    expect(mut ref p, ";", "A `;` and the change to the counter were expected here.", ref forms)?;
    if (next(ref p, ")")) {
        fail(mut ref p, "bad-for", "All three parts of a counting loop are required.",
             "Use `while` instead.")?;
    }
    parseStep(mut ref p, mut ref s)?;
    expectClose(mut ref p)?;

    add(mut ref p.counters, syntax.Name { text: copy(ref s.name), at: p.tokens[name].at });
    s.body = parseLoopBody(mut ref p)?;
    removeLast(mut ref p.counters);
    return Ok(s);
}

Result<List<syntax.Name>> parseBindings(mut ref Parser p) {
    mut List<syntax.Name> names = [];
    if (!accept(mut ref p, "(")) { return Ok(names); }
    while (true) {
        if (next(ref p, "ref") || next(ref p, "mut") || next(ref p, "&") || atDeclaration(ref p)) {
            fail(mut ref p, "bad-pattern", "Only names are written here, without types or marks.",
                 "Write `case Card(number) -> { ... }`. How the values are lent is decided by the `switch`.")?;
        }
        int t = expectName(mut ref p, "A name for the value was expected here.")?;
        add(mut ref names, syntax.Name { text: copy(ref p.tokens[t].text), at: p.tokens[t].at });
        if (!accept(mut ref p, ",")) { break; }
    }
    expectClose(mut ref p)?;
    return Ok(names);
}

Result<int> parseCaseName(mut ref Parser p) {
    int name = take(mut ref p);
    if (next(ref p, ".") || next(ref p, "::")) {
        complainAt(mut ref p, name, "bad-pattern", "A `case` names only the case, not its enum.",
                   "Write `case Card(number) -> { ... }`.");
        take(mut ref p);
        return expect(mut ref p, "type name", "The name of a case was expected here.", "");
    }
    return Ok(name);
}

Result<syntax.Arm> parseArm(mut ref Parser p) {
    mut syntax.Arm a = makeArm("default", here(ref p));
    if (!accept(mut ref p, "default")) {
        expect(mut ref p, "case", "A `case` was expected here.", "Write `case Name -> { ... }`.")?;
        if (next(ref p, "type name")) {
            a.kind = "case";
            int name = parseCaseName(mut ref p)?;
            a.text = copy(ref p.tokens[name].text);
            a.names = parseBindings(mut ref p)?;
        } else {
            a.kind = "literal";
            a.negative = accept(mut ref p, "-");
            String k = peek(ref p, 0);
            if (k != "whole number" && k != "number" && k != "text" && k != "true" && k != "false") {
                fail(mut ref p, "bad-pattern", "A `case` is followed by a case name or a plain value.", "")?;
            }
            int value = take(mut ref p);
            a.text = copy(ref p.tokens[value].text);
        }
    }
    if (next(ref p, ",") || next(ref p, "|")) {
        fail(mut ref p, "bad-pattern", "Each `case` handles one possibility.", "Write a separate `case`.")?;
    }
    if (!next(ref p, "->")) {
        fail(mut ref p, "bad-arm", "A `->` was expected here.", "Write `case Name -> { ... }`.")?;
    }
    take(mut ref p);
    if (!next(ref p, "{")) {
        fail(mut ref p, "missing-braces", "A `case` always has braces, even for one line.",
             "Write `case Name -> { ... }`.")?;
    }
    a.body = parseBlock(mut ref p)?;
    if (accept(mut ref p, ",")) {
        complainAt(mut ref p, p.i - 1, "trailing-comma", "There is no `,` between cases.", "Remove this `,`.");
    }
    return Ok(a);
}

Result<syntax.Stmt> parseSwitch(mut ref Parser p) {
    mut syntax.Stmt s = makeStmt("switch", here(ref p));
    int word = take(mut ref p);
    expect(mut ref p, "(", "A `(` was expected here.", "Write `switch (ref value) { ... }`.")?;
    s.mark = parseMark(mut ref p);
    if (s.mark == "mut") {
        fail(mut ref p, "borrow-spelling", "`mut` alone has no meaning here.",
             "Write `mut ref` to change the value.")?;
    }
    s.value = parseExpr(mut ref p)?;
    expectClose(mut ref p)?;
    expect(mut ref p, "{", "A `{` was expected here.", "")?;
    boolean in_switch = p.in_switch;
    p.in_switch = true;
    mut boolean plain = false;
    mut boolean cases = false;
    mut long other = 0;             // where `default` is
    while (!next(ref p, "}")) {
        syntax.Arm a = parseArm(mut ref p)?;
        if (other > 0) {
            messages.report(mut ref p.errors, a.at, "bad-default", "`default` must be the last one.", "", "");
        }
        if (a.kind == "literal") { plain = true; }
        if (a.kind == "case") { cases = true; }
        if (a.kind == "default") { other = a.at; }
        add(mut ref s.arms, a);
    }
    take(mut ref p);
    p.in_switch = in_switch;
    if (cases && other > 0) {
        messages.report(mut ref p.errors, other, "bad-default", "A `switch` on an enum has no `default`.",
                        "List every case instead.", "");
    }
    if (cases && plain) {
        complainAt(mut ref p, word, "bad-pattern", "A `switch` cannot mix case names and plain values.", "");
    }
    if (plain && !cases && other == 0) {
        complainAt(mut ref p, word, "bad-default", "A `switch` on a number or text must end with `default`.",
                   "Add `default -> { ... }`.");
    }
    if (s.arms.length == 0) { complainAt(mut ref p, word, "bad-arm", "This `switch` has no cases.", ""); }
    return Ok(s);
}

boolean isAssign(ref String k) {
    return k == "=" || k == "+=" || k == "-=" || k == "*=" || k == "/=" || k == "%="
        || k == "&=" || k == "|=" || k == "^=" || k == "<<=";
}

// A place is something with a name: a variable, or a field or item inside one.
public boolean isPlace(ref syntax.Tree tree, int e) {
    mut int root = e;
    while (tree.exprs[root].kind == "field" || tree.exprs[root].kind == "index") { root = tree.exprs[root].left; }
    return tree.exprs[root].kind == "name";
}

Result<syntax.Stmt> parseDeclaration(mut ref Parser p) {
    mut syntax.Stmt s = makeStmt("declare", here(ref p));
    int first = p.i;
    s.mark = parseMark(mut ref p);
    if (s.mark == "ref" || s.mark == "mut ref") {
        p.i = first;
        fail(mut ref p, "stored-borrow", "A borrow cannot be stored in a variable.",
             "Use the value where it is, or make a copy.")?;
    }
    s.type = parseType(mut ref p, false)?;
    int name = expectName(mut ref p, "The name of the variable was expected here.")?;
    s.name = copy(ref p.tokens[name].text);
    if (next(ref p, ";")) {
        fail(mut ref p, "no-starting-value", "A variable always has a starting value.",
             "Write `int count = 0;`.")?;
    }
    if (next(ref p, "(")) {
        fail(mut ref p, "nested-function", "A function cannot be declared inside another.", "Move it outside.")?;
    }
    if (next(ref p, ",")) {
        fail(mut ref p, "one-variable", "Each statement declares or changes one variable.",
             "Write a separate statement for each.")?;
    }
    expect(mut ref p, "=", "A `=` and a starting value were expected here.", "")?;
    s.value = parseExpr(mut ref p)?;
    expectSemi(mut ref p)?;
    return Ok(s);
}

Result<syntax.Stmt> parseStatement(mut ref Parser p) {
    int t = p.i;
    String k = peek(ref p, 0);
    long at = here(ref p);
    if (k == "if") { return parseIf(mut ref p); }
    if (k == "for") { return parseFor(mut ref p); }
    if (k == "switch") { return parseSwitch(mut ref p); }
    if (k == "while") {
        mut syntax.Stmt s = makeStmt("while", at);
        take(mut ref p);
        s.value = parseCondition(mut ref p)?;
        s.body = parseLoopBody(mut ref p)?;
        return Ok(s);
    }
    if (k == "return") {
        mut syntax.Stmt s = makeStmt("return", at);
        take(mut ref p);
        if (!next(ref p, ";") && !next(ref p, "}")) { s.value = parseExpr(mut ref p)?; }
        expectSemi(mut ref p)?;
        return Ok(s);
    }
    if (k == "break" || k == "continue") {
        take(mut ref p);
        if (k == "break" && p.in_switch) {
            complainAt(mut ref p, t, "break-in-switch", "`break` cannot be used directly inside a `switch`.",
                       "Only one case runs, so remove it. To leave a loop around the `switch`, use `return` "
                       + "or a `boolean` that the loop checks.");
        } else if (p.loops == 0) {
            complainAt(mut ref p, t, "outside-loop", "This is only for use inside a loop.", "");
        }
        expectSemi(mut ref p)?;
        return Ok(makeStmt(k, at));
    }
    if (k == "else") { fail(mut ref p, "unexpected", "This `else` has no `if`.", "")?; }
    if (k == "case" || k == "default") {
        fail(mut ref p, "unexpected", "This is only for use directly inside a `switch`.", "")?;
    }
    if (k == "void") {
        fail(mut ref p, "nested-function", "A function cannot be declared inside another.", "Move it outside.")?;
    }
    if (k == "struct" || k == "enum") {
        fail(mut ref p, "nested-type", "Types are declared outside functions.", "Move it outside.")?;
    }
    if (k == "{") {
        fail(mut ref p, "loose-block", "A block belongs to an `if`, a loop, a `case` or a function.",
             "Remove the braces.")?;
    }
    if (k == ";") { fail(mut ref p, "loose-semicolon", "There is no statement here.", "Remove this `;`.")?; }
    if (k == "mut" || k == "ref" || k == "&" || atDeclaration(ref p)) { return parseDeclaration(mut ref p); }

    mut syntax.Stmt s = makeStmt("expr", at);
    s.value = parseExpr(mut ref p)?;
    boolean right_shift = joined(ref p, p.i, ">", ">=");
    if (right_shift || isAssign(ref p.tokens[p.i].kind)) {
        if (!isPlace(ref p.tree, s.value)) {
            fail(mut ref p, "bad-assignment", "Only a variable, a field or an item can be assigned to.", "")?;
        }
        checkCounter(mut ref p, s.value);
        s.kind = "assign";
        s.op = peek(ref p, 0);
        take(mut ref p);
        if (right_shift) {
            s.op = ">>=";
            take(mut ref p);
        }
        s.target = s.value;
        s.value = parseExpr(mut ref p)?;
    }
    expectSemi(mut ref p)?;
    return Ok(s);
}

// After an error, moves past the statement or declaration that began at `from`.
void skipFrom(mut ref Parser p, int from, boolean inside_block) {
    int error = p.i;
    mut int depth = 0;
    mut int parens = 0;                 // how many `(` are open since `from`
    boolean is_for = p.tokens[from].kind == "for";
    p.i = from;
    while (!next(ref p, "end")) {
        boolean past = p.i >= error;
        if (next(ref p, "(")) {
            parens += 1;
        } else if (next(ref p, ")")) {
            parens -= 1;
        } else if (next(ref p, "{")) {
            depth += 1;
        } else if (next(ref p, "}")) {
            if (depth == 0) {
                if (!inside_block) { p.i += 1; }        // a stray brace
                return;
            }
            depth -= 1;
            String after = peek(ref p, 1);
            boolean goes_on = after == "else" || after == ";" || after == "," || after == ")" || after == ".";
            if (depth == 0 && past && !goes_on) {
                p.i += 1;
                return;
            }
        } else if (next(ref p, ";") && depth == 0 && past && !(parens > 0 && is_for)) {
            p.i += 1;                   // inside `for (a; b; c)`, a `;` does not end the statement
            return;
        }
        p.i += 1;
    }
}

Result<List<syntax.Stmt>> parseBlock(mut ref Parser p) {
    enter(mut ref p)?;
    int open = expect(mut ref p, "{", "A `{` was expected here.", "")?;
    mut List<syntax.Stmt> block = [];
    while (!next(ref p, "}")) {
        if (next(ref p, "end")) {
            messages.reportRelated(mut ref p.errors, here(ref p), "missing-brace",
                                   "The file ends before this block is closed.", "Add the missing `}`.", "",
                                   p.tokens[open].at);
            p.nest -= 1;
            return Ok(block);
        }
        int from = p.i;
        int nest = p.nest;
        int loops = p.loops;
        boolean in_switch = p.in_switch;
        boolean no_struct = p.no_struct;
        int counters = p.counters.length;
        switch (parseStatement(mut ref p)) {
            case Ok(s) -> { add(mut ref block, s); }
            case Fail(reported) -> {
                p.nest = nest;
                p.loops = loops;
                p.in_switch = in_switch;
                p.no_struct = no_struct;
                while (p.counters.length > counters) { removeLast(mut ref p.counters); }
                skipFrom(mut ref p, from, true);
            }
        }
    }
    take(mut ref p);
    p.nest -= 1;
    return Ok(block);
}

// ---- Declarations ----

// A parameter such as `boolean before(ref T a, ref T b)`, from the `(` on. It is stored as a declaration of its own.
Result<syntax.Param> parseFunctionParam(mut ref Parser p, long at, int result, int name) {
    take(mut ref p);
    mut syntax.Decl d = makeDecl(ref p, p.tokens[name].at);
    d.kind = "parameter";
    d.name = copy(ref p.tokens[name].text);
    d.result = result;
    d.params = parseParams(mut ref p, false)?;
    add(mut ref p.tree.decls, d);
    syntax.Param param = syntax.Param {
        mark: "function", at: at, type: result, name: copy(ref p.tokens[name].text), decl: p.tree.decls.length - 1
    };
    for (ref syntax.Param old : p.functions) {
        if (old.name == param.name) {
            messages.reportRelated(mut ref p.errors, p.tokens[name].at, "repeated-name",
                                   "This name is already declared.", "Choose another name.", ref old.name, old.at);
        }
    }
    add(mut ref p.functions, copy(ref param));
    return Ok(param);
}

// After the `(`, up to and including the `)`. Only the parameters of a function can be functions themselves.
Result<List<syntax.Param>> parseParams(mut ref Parser p, boolean functions) {
    mut List<syntax.Param> params = [];
    if (accept(mut ref p, ")")) { return Ok(params); }
    while (true) {
        long at = here(ref p);
        String mark = parseMark(mut ref p);
        boolean nothing = next(ref p, "void") && peek(ref p, 1) == "name" && peek(ref p, 2) == "(";
        int type = parseType(mut ref p, functions && nothing)?;
        int name = expectName(mut ref p, "A name was expected after the type.")?;
        if (functions && next(ref p, "(")) {
            if (mark != "") {
                messages.report(mut ref p.errors, at, "ref-not-needed", "A function is passed without a mark.",
                                "Remove the mark.", "");
            }
            add(mut ref params, parseFunctionParam(mut ref p, at, type, name)?);
        } else {
            add(mut ref params, syntax.Param {
                mark: mark, at: at, type: type, name: copy(ref p.tokens[name].text), decl: -1
            });
        }
        if (!accept(mut ref p, ",")) { break; }
    }
    expectClose(mut ref p)?;
    return Ok(params);
}

Result<List<syntax.Param>> parseFields(mut ref Parser p) {
    mut List<syntax.Param> fields = [];
    expect(mut ref p, "{", "A `{` was expected here.", "")?;
    while (!accept(mut ref p, "}")) {
        int first = p.i;
        long at = here(ref p);
        String mark = parseMark(mut ref p);
        if (mark == "mut") {
            complainAt(mut ref p, first, "field-mark", "A field is written without `mut`.",
                       "Remove it. A field can change if the variable holding the struct is `mut`.");
        } else if (mark != "") {
            complainAt(mut ref p, first, "stored-borrow", "A borrow cannot be stored in a struct.",
                       "Remove the mark, so that the struct owns the value.");
        }
        int type = parseType(mut ref p, false)?;
        int name = expectName(mut ref p, "The name of the field was expected here.")?;
        if (next(ref p, "(")) {
            fail(mut ref p, "habit-class", "A struct holds only data.", "Move the function outside.")?;
        }
        if (next(ref p, ",")) {
            complain(mut ref p, "missing-semicolon", "Each field of a struct ends with `;`.",
                     "Write `;` instead of `,`.");
            take(mut ref p);
        } else {
            expectSemi(mut ref p)?;
        }
        add(mut ref fields, syntax.Param {
            mark: "", at: at, type: type, name: copy(ref p.tokens[name].text), decl: -1
        });
    }
    return Ok(fields);
}

Result<List<syntax.EnumCase>> parseCases(mut ref Parser p) {
    mut List<syntax.EnumCase> cases = [];
    expect(mut ref p, "{", "A `{` was expected here.", "")?;
    while (true) {
        if (cases.length > 0 && next(ref p, "}")) { break; }        // the last `,` is optional
        int name = expectTypeName(mut ref p)?;
        mut List<syntax.Param> values = [];
        if (accept(mut ref p, "(")) {
            values = parseParams(mut ref p, false)?;
            if (values.length == 0) {
                complainAt(mut ref p, name, "empty-case", "A case without data has no parentheses.",
                           "Remove the `()`.");
            }
            for (ref syntax.Param v : values) {
                if (v.mark != "") {
                    messages.report(mut ref p.errors, v.at, "stored-borrow",
                                    "A case owns its values, so they have no mark.", "Remove the mark.", "");
                }
            }
        }
        add(mut ref cases, syntax.EnumCase {
            at: p.tokens[name].at, name: copy(ref p.tokens[name].text), values: values
        });
        if (!accept(mut ref p, ",")) { break; }
    }
    expect(mut ref p, "}", "A `,` or `}` was expected here.", "")?;
    return Ok(cases);
}

Result<syntax.Contract> parseContract(mut ref Parser p) {
    mut syntax.Contract c = syntax.Contract {
        ensures_: next(ref p, "ensures"), at: here(ref p), only_case: "", names: [], value: -1
    };
    take(mut ref p);
    if (next(ref p, "case")) {
        if (!c.ensures_) { fail(mut ref p, "bad-contract", "`case` can only follow `ensures`.", "")?; }
        take(mut ref p);
        if (!next(ref p, "type name")) {
            fail(mut ref p, "bad-pattern", "The name of a case was expected here.", "")?;
        }
        int name = parseCaseName(mut ref p)?;
        c.only_case = copy(ref p.tokens[name].text);
        c.names = parseBindings(mut ref p)?;
        expect(mut ref p, "->", "A `->` was expected here.", "Write `ensures case Some(i) -> i >= 0`.")?;
    }
    p.no_struct = true;
    c.value = parseExpr(mut ref p)?;
    p.no_struct = false;
    if (next(ref p, ";") || next(ref p, ",")) {
        complain(mut ref p, "bad-contract", "Nothing separates contracts from each other or the body.",
                 "Remove this.");
        take(mut ref p);
    }
    return Ok(c);
}

syntax.Decl makeDecl(ref Parser p, long at) {
    return syntax.Decl {
        kind: "function", public_: false, at: at, name: "", type_params: [], params: [], cases: [], result: -1,
        contracts: [], body: [], first_expr: p.tree.exprs.length, end_expr: 0, first_type: p.tree.types.length,
        end_type: 0, parent: -1
    };
}

// The `<T>` or `<key T>` after the name of a function.
Result<List<syntax.TypeParam>> parseTypeParams(mut ref Parser p) {
    mut List<syntax.TypeParam> params = [];
    take(mut ref p);
    while (true) {
        boolean key = nextWord(ref p, "key") && peek(ref p, 1) != "," && peek(ref p, 1) != ">";
        if (key) { take(mut ref p); }
        int name = expectTypeName(mut ref p)?;
        for (ref syntax.TypeParam old : params) {
            if (old.name == p.tokens[name].text) {
                messages.reportRelated(mut ref p.errors, p.tokens[name].at, "repeated-name",
                                       "This name is already declared.", "Choose another name.",
                                       ref p.tokens[name].text, old.at);
            }
        }
        add(mut ref params, syntax.TypeParam { at: p.tokens[name].at, name: copy(ref p.tokens[name].text), key: key });
        if (params.length > 8) { fail(mut ref p, "too-many-types", "A function can take at most 8 types.", "")?; }
        if (next(ref p, ":") || nextWord(ref p, "extends")) {
            fail(mut ref p, "habit-bound", "The only condition for a type is `key`.",
                 "Write `<key T>` if the function compares values with `==` or uses them as keys.")?;
        }
        if (!accept(mut ref p, ",")) { break; }
    }
    expect(mut ref p, ">", "A `>` was expected here.", "Write `void reverse<T>(mut ref List<T> items)`.")?;
    return Ok(params);
}

Result<void> parseFunction(mut ref Parser p, mut ref syntax.Decl d) {
    if ((next(ref p, "name") || next(ref p, "type name")) && peek(ref p, 1) == "(") {
        fail(mut ref p, "no-return-type", "A function starts with the type it returns.",
             "Write `void` if it returns nothing.")?;
    }
    d.result = parseType(mut ref p, true)?;
    int name = expectName(mut ref p, "The name of a function was expected here.")?;
    d.at = p.tokens[name].at;
    d.name = copy(ref p.tokens[name].text);
    if (next(ref p, "=") || next(ref p, ";")) {
        fail(mut ref p, "global-variable", "There are no global variables.",
             "Declare it in a function, and pass it to those that need it.")?;
    }
    if (next(ref p, "<")) { d.type_params = parseTypeParams(mut ref p)?; }
    expect(mut ref p, "(", "A `(` was expected here.", "")?;
    d.params = parseParams(mut ref p, true)?;
    if (d.name == "main") {
        boolean plain = p.tree.types[d.result].name == "void";
        int inside = p.tree.types[d.result].first;
        boolean result = p.tree.types[d.result].name == "Result" && inside >= 0
            && p.tree.types[inside].name == "void";
        if (d.params.length > 0 || d.type_params.length > 0 || !(plain || result)) {
            complainAt(mut ref p, name, "bad-main", "`main` has no parameters and returns no value.",
                       "Write `void main()` or `Result<void> main()`.");
        }
    }
    if (next(ref p, "->") || next(ref p, ":")) {
        fail(mut ref p, "habit-function", "The type that a function returns comes first.",
             "Write `int name(int x) { ... }`.")?;
    }
    while (next(ref p, "requires") || next(ref p, "ensures")) {
        add(mut ref d.contracts, parseContract(mut ref p)?);
    }
    d.body = parseBody(mut ref p)?;
    return Ok();
}

Result<syntax.Decl> parseDecl(mut ref Parser p) {
    boolean public_ = accept(mut ref p, "public");
    mut syntax.Decl d = makeDecl(ref p, here(ref p));
    d.public_ = public_;
    if (next(ref p, "struct") || next(ref p, "enum")) {
        d.kind = peek(ref p, 0);
        take(mut ref p);
        int name = expectTypeName(mut ref p)?;
        d.at = p.tokens[name].at;
        d.name = copy(ref p.tokens[name].text);
        if (next(ref p, "<")) {
            fail(mut ref p, "not-supported", "Only functions can take a type so far.",
                 "Write one struct or enum for each type.")?;
        }
        if (d.kind == "struct") { d.params = parseFields(mut ref p)?; } else { d.cases = parseCases(mut ref p)?; }
        if (next(ref p, ";")) {
            complain(mut ref p, "loose-semicolon", "No `;` follows a struct or an enum.", "Remove this `;`.");
            take(mut ref p);
        }
        return Ok(d);
    }
    failIfHabit(mut ref p)?;
    if (next(ref p, "mut")) {
        fail(mut ref p, "global-variable", "There are no global variables.",
             "Declare it in a function, and pass it to those that need it.")?;
    }
    if (next(ref p, "<")) {
        fail(mut ref p, "habit-type-parameters", "The types that a function takes come after its name.",
             "Write `void reverse<T>(mut ref List<T> items)`.")?;
    }
    if (!isPlainType(ref p, peek(ref p, 0)) && !next(ref p, "void") && !next(ref p, "type name")
        && !next(ref p, "name")) {
        fail(mut ref p, "expected-declaration", "Only a `struct`, an `enum` or a function can start here.",
             "Statements belong inside a function, such as `void main() { ... }`.")?;
    }
    parseFunction(mut ref p, mut ref d)?;
    d.end_expr = p.tree.exprs.length;
    d.end_type = p.tree.types.length;
    return Ok(d);
}

// Only simple names, so that an import can never lead out of the program's folder, and means the same on systems
// where capital letters do not matter.
boolean isModuleName(ref String name) {
    for (String c : chars(ref name)) {
        if (!lexer.isSmall(ref c) && !lexer.isDigit(ref c) && c != "_") { return false; }
    }
    return true;
}

Result<void> parseImport(mut ref Parser p) {
    int first = take(mut ref p);
    mut String path = "";
    mut String last = "";
    mut boolean good = true;                // only then does anything outside the compiler get to see the path
    while (true) {
        if (!next(ref p, "name")) {
            fail(mut ref p, "bad-import", "A file is imported by its path.",
                 "Write `import shop/prices;` for the file shop/prices.mt.")?;
        }
        int token = take(mut ref p);
        last = copy(ref p.tokens[token].text);
        if (!isModuleName(ref last)) {
            good = false;
            complainAt(mut ref p, token, "bad-import", "A path has only small letters, digits and `_`.",
                       "Rename the file or the folder.");
        }
        path += last;
        if (!accept(mut ref p, "/")) {
            if (path == "std") {
                good = false;
                complainAt(mut ref p, token, "bad-import", "`std` is the library that comes with Mote.",
                           "Import one part of it: `import std/strings;`.");
            }
            break;
        }
        path += "/";
    }
    if (next(ref p, ".") || next(ref p, "type name") || next(ref p, "text")) {
        fail(mut ref p, "bad-import", "A file is imported by its path.",
             "Write `import shop/prices;` for the file shop/prices.mt.")?;
    }
    if (has(ref p.imports, ref last)) {
        complainAt(mut ref p, p.i - 1, "repeated-name", "A module with this name is already imported.",
                   "Rename one of the files.");
    } else {
        if (good) {
            add(mut ref p.tree.imports, syntax.Import { at: p.tokens[first].at, path: path, name: copy(ref last) });
        }
        put(mut ref p.imports, last, true);
    }
    return expectSemi(mut ref p);
}

public void parse(mut ref Parser p) {
    p.imports = Map {};
    while (next(ref p, "import")) {
        int from = p.i;
        switch (parseImport(mut ref p)) {
            case Ok -> { }
            case Fail(reported) -> { skipFrom(mut ref p, from, false); }
        }
    }
    while (!next(ref p, "end")) {
        int from = p.i;
        p.nest = 0;
        p.loops = 0;
        p.in_switch = false;
        p.no_struct = false;
        p.counters = [];
        p.functions = [];
        switch (parseDecl(mut ref p)) {
            case Ok(d) -> {
                for (ref syntax.Param f : p.functions) {
                    p.tree.decls[f.decl].parent = p.tree.decls.length;
                    p.tree.decls[f.decl].public_ = d.public_;
                }
                add(mut ref p.tree.decls, d);
            }
            case Fail(reported) -> { skipFrom(mut ref p, from, false); }
        }
    }
}
