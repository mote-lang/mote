// The Mote compiler, written in Mote. It reads one program and writes either C or a list of errors.
//
// The first line of its input says what to do, and the program follows on the next line:
//
//     json build input
//
// The first word is `json` or `text`, for the errors. The second is `build`, or `check` to look only for
// errors. The rest is the name of the file, for the messages.
//
// To get an executable file, the second word is `mac` or `linux`. The size of the runtime in bytes comes after
// it, and then the runtime itself, runtime/runtime.mt, goes before the program:
//
//     json mac 41234 input
//
// It ends with code 0 if the program was accepted, 1 if there were errors, and 2 if something else
// went wrong. It can only use what the last file in stages/ understands: see docs/COMPILER.md.
//
// The parts, in order: errors, lexer, parser, types, checker, generator for C, native code, main.

// ---- Errors ----
// `message` and `fix` are always written by the compiler. Text from the source goes only into the
// last four fields, so that a hostile name or comment cannot pass as a message.

struct Error {
    long at;                // the line and column in one number: see `place`
    long related;           // 0 if there is none
    String code;
    String message;
    String fix;             // empty if there is none
    String quoted;
    String expected;
    String found;
    String similar;         // a name that exists, and may be the one that was meant
}

struct Errors {
    List<Error> list;
    int budget;             // what `suggest` may still do, so that a hostile program cannot keep it busy
}

long place(int line, int column) { return toLong(line) * 10_000_000 + column; }
int lineOf(long at) { return toInt(at / 10_000_000); }
int columnOf(long at) { return toInt(at % 10_000_000); }

String shorten(ref String text) {
    if (countBytes(ref text) <= 60) {
        return copy(ref text);
    }
    mut String short = "";
    for (ref String c : chars(ref text)) {
        if (countBytes(ref short) + countBytes(ref c) > 60) {
            return short;
        }
        short += c;
    }
    return short;
}

void addError(mut ref Errors errors, Error error) {
    if (errors.list.length == 50) {
        return;
    }
    for (ref Error old : errors.list) {     // one error for each place is enough
        if (old.at == error.at) {
            return;
        }
    }
    add(mut ref errors.list, error);
}

void reportRelated(mut ref Errors errors, long at, ref String code, ref String message, ref String fix,
                   ref String quoted, long related) {
    addError(mut ref errors, Error {
        at: at, related: related, code: copy(ref code), message: copy(ref message), fix: copy(ref fix),
        quoted: shorten(ref quoted), expected: "", found: "", similar: ""
    });
}

void report(mut ref Errors errors, long at, ref String code, ref String message, ref String fix,
            ref String quoted) {
    reportRelated(mut ref errors, at, ref code, ref message, ref fix, ref quoted, 0);
}

void reportTypes(mut ref Errors errors, long at, ref String code, ref String message, ref String fix,
                 ref String expected, ref String found) {
    addError(mut ref errors, Error {
        at: at, related: 0, code: copy(ref code), message: copy(ref message), fix: copy(ref fix),
        quoted: "", expected: shorten(ref expected), found: shorten(ref found), similar: ""
    });
}

int least(int a, int b) {
    if (a < b) { return a; }
    return b;
}

// How many characters must be added, removed, replaced or swapped with the next to turn one name into
// the other.
int distance(ref List<String> a, ref List<String> b) {
    mut List<List<int>> rows = [];      // `rows[i][j]` compares the first `i` characters with the first `j`
    for (int i = 0; i <= a.length; i++) {
        mut List<int> row = [i];
        for (int j = 1; j <= b.length; j++) {
            if (i == 0) {
                add(mut ref row, j);
                continue;
            }
            mut int best = least(rows[i - 1][j], row[j - 1]) + 1;
            if (a[i - 1] == b[j - 1]) {
                best = least(best, rows[i - 1][j - 1]);
            } else {
                best = least(best, rows[i - 1][j - 1] + 1);
            }
            if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) {
                best = least(best, rows[i - 2][j - 2] + 1);
            }
            add(mut ref row, best);
        }
        add(mut ref rows, row);
    }
    return rows[a.length][b.length];
}

// Adds the most similar of the names that exist to the error that was just reported about `name`.
void suggest(mut ref Errors errors, long at, ref String name, ref List<String> names) {
    int last = errors.list.length - 1;
    List<String> wanted = chars(ref name);
    if (last < 0 || errors.list[last].at != at || wanted.length > 40) { return; }
    mut int best = least(wanted.length / 3, 3) + 1;     // names further away than this are a guess
    for (ref String other : names) {
        List<String> letters = chars(ref other);
        if (letters[0] == "$") { continue; }        // only for the runtime
        if (letters.length > wanted.length + 3 || wanted.length > letters.length + 3) { continue; }
        errors.budget -= (wanted.length + 1) * (letters.length + 1);
        if (errors.budget < 0) { return; }
        int d = distance(ref wanted, ref letters);
        if (d > 0 && d < best) {
            best = d;
            errors.list[last].similar = copy(ref other);
        }
    }
}

String hexDigit(int n) { return slice("0123456789abcdef", n, n + 1); }

// A JSON string. The text format uses it too, because it makes control characters harmless.
String quote(ref String text) {
    mut String out = "\"";
    for (ref String c : chars(ref text)) {
        int code = toBytes(ref c)[0];
        if (c == "\"" || c == "\\") {
            out += "\\" + c;
        } else if (code < 32 || code == 127) {
            out += "\\u00" + hexDigit(code / 16) + hexDigit(code % 16);
        } else {
            out += c;
        }
    }
    return out + "\"";
}

String jsonField(ref String name, ref String text) {
    return ", \"" + name + "\": " + quote(ref text);
}

String jsonSource(ref String name, ref String text) {
    if (text == "") { return ""; }
    return jsonField(ref name, ref text);
}

String textSource(ref String name, ref String text) {
    if (text == "") { return ""; }
    return "  " + name + ": " + quote(ref text) + "\n";
}

// The errors from the first line to the last. No two have the same place.
List<Error> inOrder(ref List<Error> list) {
    mut List<long> places = [];
    mut Map<long, int> positions = Map {};
    for (int i = 0; i < list.length; i++) {
        add(mut ref places, list[i].at);
        put(mut ref positions, list[i].at, i);
    }
    sort(mut ref places);
    mut List<Error> sorted = [];
    for (long at : places) {
        int i = orStop(get(ref positions, at), "every place belongs to an error");
        add(mut ref sorted, copy(ref list[i]));
    }
    return sorted;
}

void printErrors(mut ref Errors errors, ref String file, boolean json) {
    errors.list = inOrder(ref errors.list);
    mut String out = "";
    if (json) {
        out += "{\"ok\": " + toString(errors.list.length == 0) + ", \"errors\": [";
    }
    for (int i = 0; i < errors.list.length; i++) {
        String line = toString(lineOf(errors.list[i].at));
        String column = toString(columnOf(errors.list[i].at));
        long related = errors.list[i].related;
        if (json) {
            if (i > 0) { out += ","; }
            out += "\n  {\"line\": " + line + ", \"column\": " + column;
            out += jsonField("file", ref file) + jsonField("code", ref errors.list[i].code);
            out += jsonField("message", ref errors.list[i].message) + jsonSource("fix", ref errors.list[i].fix);
            out += jsonSource("quoted", ref errors.list[i].quoted);
            out += jsonSource("expected", ref errors.list[i].expected);
            out += jsonSource("found", ref errors.list[i].found);
            out += jsonSource("similar", ref errors.list[i].similar);
            if (related > 0) {
                out += ", \"related\": {\"line\": " + toString(lineOf(related));
                out += ", \"column\": " + toString(columnOf(related)) + "}";
            }
            out += "}";
        } else {
            out += file + ":" + line + ":" + column + ": error [" + errors.list[i].code + "]: ";
            out += errors.list[i].message + "\n";
            out += textSource("source says", ref errors.list[i].quoted);
            out += textSource("expected", ref errors.list[i].expected);
            out += textSource("found", ref errors.list[i].found);
            out += textSource("similar name", ref errors.list[i].similar);
            if (related > 0) {
                out += "  see also: line " + toString(lineOf(related)) + ", column ";
                out += toString(columnOf(related)) + "\n";
            }
            if (errors.list[i].fix != "") { out += "  fix: " + errors.list[i].fix + "\n"; }
        }
    }
    if (json) {
        if (errors.list.length > 0) { out += "\n"; }
        print(out + "]}");
    } else if (out != "") {
        print(slice(ref out, 0, countChars(ref out) - 1));      // `print` adds the last new line
    }
}

// ---- Lexer: turns source text into tokens ----

struct Token {
    String kind;        // a symbol or a word of the language, exactly as written, or one of:
                        // `name`, `type name`, `whole number`, `number`, `text`, `bad`, `end`
    String text;        // exactly as in the source; a text includes its quotes
    long at;
}

struct Lexer {
    List<String> chars;
    int i;
    int line;
    int column;
    Map<String, String> words;      // what each word of the language is
    List<Token> tokens;
    Errors errors;
    boolean trusted;                // this is the runtime, which may write names that start with `$`
}

Map<String, String> languageWords() {
    mut Map<String, String> words = Map {};
    for (String w : split("int long double byte boolean", " ")) {
        put(mut ref words, w, "plain type");
    }
    String keywords = "struct enum void mut ref if else switch case default for while break continue return "
        + "true false requires ensures";
    for (String w : split(ref keywords, " ")) {
        put(mut ref words, w, "keyword");
    }
    String reserved = "class interface new this null static public private var let const function fn try "
        + "catch throw import module spawn unsafe";
    for (String w : split(ref reserved, " ")) {
        put(mut ref words, w, "reserved");
    }
    String symbols = "=== !== -> => == != <= >= && || += -= *= /= %= ++ -- .. :: ?? ( ) { } [ ] ; , . : = < > "
        + "+ - * / % ! ? & |";
    for (String s : split(ref symbols, " ")) {
        put(mut ref words, s, "symbol");
    }
    return words;
}

boolean isDigit(ref String c) { return c >= "0" && c <= "9"; }
boolean isSmall(ref String c) { return c >= "a" && c <= "z"; }
boolean isCapital(ref String c) { return c >= "A" && c <= "Z"; }
boolean isWord(ref String c) { return isDigit(ref c) || isSmall(ref c) || isCapital(ref c) || c == "_"; }

// The character this many places ahead, or empty text after the last one.
String ahead(ref Lexer l, int n) {
    if (l.i + n < l.chars.length) {
        return copy(ref l.chars[l.i + n]);
    }
    return "";
}

boolean ended(ref Lexer l) { return l.i >= l.chars.length; }

void advance(mut ref Lexer l, int n) {
    for (int k = 0; k < n; k++) {
        if (l.i < l.chars.length) {
            if (l.chars[l.i] == "\n") {
                l.line += 1;
                l.column = 1;
            } else {
                l.column += 1;
            }
            l.i += 1;
        }
    }
}

String textFrom(ref Lexer l, int start) {
    mut String text = "";
    for (int i = start; i < l.i; i++) {
        text += l.chars[i];
    }
    return text;
}

void skipSpaceAndComments(mut ref Lexer l) {
    while (true) {
        String c = ahead(ref l, 0);
        if (c == " " || c == "\t" || c == "\r" || c == "\n") {
            advance(mut ref l, 1);
        } else if (c == "/" && ahead(ref l, 1) == "/") {
            while (!ended(ref l) && ahead(ref l, 0) != "\n") { advance(mut ref l, 1); }
        } else if (c == "/" && ahead(ref l, 1) == "*") {
            report(mut ref l.errors, place(l.line, l.column), "habit-block-comment",
                   "There are no block comments.", "Start each line of the comment with `//`.", "/*");
            advance(mut ref l, 2);
            while (!ended(ref l) && !(ahead(ref l, 0) == "*" && ahead(ref l, 1) == "/")) {
                advance(mut ref l, 1);
            }
            advance(mut ref l, 2);
        } else {
            return;
        }
    }
}

void lexText(mut ref Lexer l) {
    long start = place(l.line, l.column);
    int begin = l.i;
    String mark = ahead(ref l, 0);
    advance(mut ref l, 1);
    while (!ended(ref l) && ahead(ref l, 0) != mark && ahead(ref l, 0) != "\n") {
        if (ahead(ref l, 0) == "\\") {
            String next = ahead(ref l, 1);
            boolean known = next == "n" || next == "t" || next == "r" || next == "\"" || next == "\\";
            if (!known && mark == "\"") {
                report(mut ref l.errors, place(l.line, l.column), "bad-escape", "This escape is not known.",
                       "Use one of \\n \\t \\r \\\" \\\\.", "\\");
            }
            advance(mut ref l, 1);
            if (ended(ref l) || ahead(ref l, 0) == "\n") { break; }
        }
        advance(mut ref l, 1);
    }
    if (ended(ref l) || ahead(ref l, 0) == "\n") {
        report(mut ref l.errors, start, "unfinished-text", "This text has no closing quote on the same line.",
               "Close it with `\"`, and write \\n for a new line.", textFrom(ref l, begin));
        return;
    }
    advance(mut ref l, 1);
    if (mark == "'") {
        report(mut ref l.errors, start, "habit-single-quote", "Text is written in double quotes.",
               "Write \"...\". One character is also a String.", textFrom(ref l, begin));
    }
}

// Reads digits and `_`. Returns whether every `_` has a digit after it.
boolean lexDigits(mut ref Lexer l) {
    mut boolean good = true;
    while (isDigit(ahead(ref l, 0)) || ahead(ref l, 0) == "_") {
        if (ahead(ref l, 0) == "_" && !isDigit(ahead(ref l, 1))) { good = false; }
        advance(mut ref l, 1);
    }
    return good;
}

String withoutMarks(ref String digits) { return join(split(ref digits, "_"), ""); }

String lexNumber(mut ref Lexer l) {
    long start = place(l.line, l.column);
    int begin = l.i;
    mut String kind = "whole number";
    mut boolean good = lexDigits(mut ref l);
    String whole = withoutMarks(textFrom(ref l, begin));
    if (ahead(ref l, 0) == "." && isDigit(ahead(ref l, 1))) {
        kind = "number";
        advance(mut ref l, 1);
        good = lexDigits(mut ref l) && good;
    }
    if (isWord(ahead(ref l, 0))) {
        while (isWord(ahead(ref l, 0))) { advance(mut ref l, 1); }
        report(mut ref l.errors, start, "bad-number", "A number cannot contain letters.",
               "Write the number in full, without a suffix, an exponent or hexadecimal digits.",
               textFrom(ref l, begin));
    } else if (!good) {
        report(mut ref l.errors, start, "bad-number", "`_` in a number must have a digit on both sides.", "",
               textFrom(ref l, begin));
    } else if (slice(ref whole, 0, 1) == "0" && countBytes(ref whole) > 1) {
        report(mut ref l.errors, start, "bad-number", "A number cannot start with an extra 0.",
               "Remove the 0 at the start.", textFrom(ref l, begin));
    } else if (kind == "whole number" && !fitsLong("-" + whole)) {
        report(mut ref l.errors, start, "bad-number", "This number does not fit in a `long`.", "",
               textFrom(ref l, begin));
    }
    return kind;
}

boolean fitsLong(ref String digits) {
    switch (parseLong(ref digits)) {
        case Ok(x) -> { return true; }
        case Fail(message) -> { return false; }
    }
}

// Finds the symbol that starts here, or empty text. Longer ones come first.
String lexSymbol(ref Lexer l) {
    String one = ahead(ref l, 0);
    String two = one + ahead(ref l, 1);
    String three = two + ahead(ref l, 2);
    if (has(ref l.words, ref three)) { return three; }
    if (has(ref l.words, ref two)) { return two; }
    if (has(ref l.words, ref one)) { return one; }
    return "";
}

void lex(mut ref Lexer l) {
    while (true) {
        skipSpaceAndComments(mut ref l);
        long at = place(l.line, l.column);
        int begin = l.i;
        String c = ahead(ref l, 0);
        mut String kind = "";
        if (c == "") {
            add(mut ref l.tokens, Token { kind: "end", text: "", at: at });
            return;
        } else if (isDigit(ref c)) {
            kind = lexNumber(mut ref l);
        } else if (c == "\"" || c == "'") {
            kind = "text";
            lexText(mut ref l);
        } else if (isWord(ref c) || (c == "$" && l.trusted)) {
            advance(mut ref l, 1);
            while (isWord(ahead(ref l, 0))) { advance(mut ref l, 1); }
            String word = textFrom(ref l, begin);
            if (has(ref l.words, ref word)) { kind = copy(ref word); }
            else if (isCapital(ref c)) { kind = "type name"; }
            else { kind = "name"; }
            if (c == "_") {
                report(mut ref l.errors, at, "bad-name", "A name must start with a letter.",
                       "Remove the `_` at the start.", ref word);
            }
        } else {
            kind = lexSymbol(ref l);
            if (kind == "") {
                advance(mut ref l, 1);
                report(mut ref l.errors, at, "bad-character", "This character has no meaning in Mote.",
                       "Names use only the letters a to z, digits and `_`.", ref c);
                kind = "bad";       // the parser stops here too, at the same place, so it is reported once
            } else {
                advance(mut ref l, countBytes(ref kind));
            }
        }
        add(mut ref l.tokens, Token { kind: kind, text: textFrom(ref l, begin), at: at });
    }
}

// ---- The syntax tree ----
// Expressions and types refer to each other by their position in a list, so that later passes can
// keep what they find out in lists of their own. -1 means that there is none.

struct TypeNode {
    String name;
    long at;
    int first;                  // the types inside `<` and `>`
    int second;
}

struct Expr {
    String kind;                // literal, name, call, struct, case, list, field, index, try, unary, binary
    String op;                  // of a unary or binary expression, or the kind of token of a literal
    long at;
    String text;                // a name, or a literal as in the source
    String owner;               // the enum of a case, if it was written
    int left;
    int right;
    List<Item> items;
    int depth;
}

struct Item {                   // an argument, a field with its value, or a list item
    String mark;                // empty, `ref`, `mut ref` or `mut`
    long at;
    String name;                // struct fields only
    int value;
}

struct Name { String text; long at; }

struct Stmt {
    String kind;                // declare, assign, expr, if, while, each, count, switch, return, break, continue
    String op;                  // of an assignment, or of the last part of a counting loop
    String mark;
    long at;
    int type;
    String name;
    int target;
    int value;
    int condition;
    int step;                   // -1 for `++` and `--`
    List<Stmt> body;
    List<Arm> arms;             // of a `switch`, or the parts of an `if`
}

struct Arm {
    String kind;                // case, literal, default; and in an `if`: if, else
    long at;
    boolean negative;           // `case -1`
    String text;
    List<Name> names;
    int condition;
    List<Stmt> body;
}

struct Param {                  // also a struct field, or a value carried by an enum case
    String mark;
    long at;
    int type;
    String name;
}

struct Contract {
    boolean ensures_;
    long at;
    String only_case;           // `ensures case Some(i) -> ...`; empty if absent
    List<Name> names;
    int value;
}

struct EnumCase { long at; String name; List<Param> values; }

struct Decl {
    String kind;                // struct, enum, function
    long at;
    String name;
    List<Param> params;         // or fields
    List<EnumCase> cases;
    int result;
    List<Contract> contracts;
    List<Stmt> body;
}

struct Tree {
    List<Decl> decls;
    List<Expr> exprs;
    List<TypeNode> types;
    List<int> calls;            // every call in the program, so checks need not walk the tree
}

// ---- Parser: turns tokens into a tree, following the grammar in docs/SYNTAX.md ----
// There are two kinds of error. `complain` records one and goes on, when the meaning is clear anyway.
// `fail` records one and returns `Fail`, which `?` passes up to the start of the statement or
// declaration. That is then skipped, so that later mistakes are still found.

struct Parser {
    List<Token> tokens;
    int i;
    Map<String, String> words;
    Tree tree;
    Errors errors;
    int nest;                   // brackets, blocks and prefixes inside each other
    int loops;                  // loops around this point in the function
    boolean in_switch;          // a `switch` is nearer than any loop
    boolean no_struct;          // in a contract, `Name {` starts the function's body
    List<Name> counters;        // of the loops around this point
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
    report(mut ref p.errors, p.tokens[token].at, ref code, ref message, ref fix, ref p.tokens[token].text);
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
    if (k == "static" || k == "public" || k == "private") {
        fail(mut ref p, "habit-modifier", "Functions and data have no `static`, `public` or `private`.",
             "Remove the word.")?;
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
        fail(mut ref p, "habit-lambda", "There is no `=>`, and functions cannot be values.",
             "A `case` is written with `->`. Otherwise declare a function.")?;
    }
    if (k == "..") {
        fail(mut ref p, "habit-range", "There are no ranges.", "Write `for (int i = 0; i < n; i++)`.")?;
    }
    if (k == "&" || k == "|") {
        fail(mut ref p, "bad-operator", "There are no bitwise operators yet.",
             "For conditions, write `&&` or `||`.")?;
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
    boolean new_line = p.i > 0 && lineOf(p.tokens[p.i - 1].at) < lineOf(here(ref p));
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
boolean isBuiltinCase(ref String s) { return s == "Some" || s == "None" || s == "Ok" || s == "Fail"; }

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
    add(mut ref p.tree.types, TypeNode { name: name, at: at, first: first, second: second });
    return p.tree.types.length - 1;
}

// Does a declaration such as `int x` or `List<int> x` start here?
boolean atDeclaration(ref Parser p) {
    String kind = peek(ref p, 0);
    String after = peek(ref p, 1);
    if (isPlainType(ref p, ref kind)) { return after != "("; }
    if (kind == "type name") { return after == "name" || after == "<" || after == "type name"; }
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
    add(mut ref p.tree.exprs, Expr {
        kind: kind, op: copy(ref p.tokens[token].kind), at: p.tokens[token].at,
        text: copy(ref p.tokens[token].text), owner: "", left: left, right: right, items: [], depth: depth
    });
    return Ok(p.tree.exprs.length - 1);
}

// `target` is about to be changed, which is an error if it is the counter of a loop around it.
void checkCounter(mut ref Parser p, int target) {
    if (p.tree.exprs[target].kind != "name") { return; }
    for (int i = p.counters.length - 1; i >= 0; i--) {
        if (p.counters[i].text == p.tree.exprs[target].text) {
            reportRelated(mut ref p.errors, p.tree.exprs[target].at, "counter-changed",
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
            for (ref Item old : p.tree.exprs[owner].items) {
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
        add(mut ref p.tree.exprs[owner].items, Item { mark: mark, at: at, name: name, value: value });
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
    parseItems(mut ref p, e, ")", true, false)?;
    add(mut ref p.tree.calls, e);
    return Ok(e);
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

Result<int> parsePrimary(mut ref Parser p) {
    int t = p.i;
    String k = peek(ref p, 0);
    if (k == "name") {
        take(mut ref p);
        if (next(ref p, "(")) { return parseCall(mut ref p, t); }
        if (next(ref p, "=>")) { failIfHabit(mut ref p)?; }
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
                complainAt(mut ref p, name, "habit-method", "There are no methods. A dot only reads a field.",
                           "Call a function: `add(mut ref items, x)`, not `items.add(x)`.");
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
    if (!next(ref p, "-") && !next(ref p, "!")) { return parsePostfix(mut ref p); }
    enter(mut ref p)?;
    int t = take(mut ref p);
    int inner = parseUnary(mut ref p)?;
    int e = makeExpr(mut ref p, "unary", t, inner, -1)?;
    p.nest -= 1;
    return Ok(e);
}

// From loosest to tightest. Only comparisons cannot be chained.
int levelOf(ref String k) {
    switch (ref k) {
        case "||" -> { return 0; }
        case "&&" -> { return 1; }
        case "==" -> { return 2; }
        case "!=" -> { return 2; }
        case "<" -> { return 2; }
        case "<=" -> { return 2; }
        case ">" -> { return 2; }
        case ">=" -> { return 2; }
        case "+" -> { return 3; }
        case "-" -> { return 3; }
        case "*" -> { return 4; }
        case "/" -> { return 4; }
        case "%" -> { return 4; }
        default -> { return -1; }
    }
}

Result<int> parseLevel(mut ref Parser p, int level) {
    if (level == 5) { return parseUnary(mut ref p); }
    mut int e = parseLevel(mut ref p, level + 1)?;
    while (levelOf(ref p.tokens[p.i].kind) == level) {
        int op = take(mut ref p);
        int right = parseLevel(mut ref p, level + 1)?;
        e = makeExpr(mut ref p, "binary", op, e, right)?;
        if (level == 2 && levelOf(ref p.tokens[p.i].kind) == 2) {
            fail(mut ref p, "chained-comparison", "Comparisons cannot be chained.", "Write `a < b && b < c`.")?;
        }
    }
    return Ok(e);
}

Result<int> parseExpr(mut ref Parser p) {
    enter(mut ref p)?;
    int e = parseLevel(mut ref p, 0)?;
    String k = peek(ref p, 0);
    if (k == "===" || k == "!==" || k == "??" || k == "&" || k == "|") { failIfHabit(mut ref p)?; }
    p.nest -= 1;
    return Ok(e);
}

// ---- Statements ----

Stmt makeStmt(String kind, long at) {
    return Stmt {
        kind: kind, op: "", mark: "", at: at, type: -1, name: "", target: -1, value: -1, condition: -1,
        step: -1, body: [], arms: []
    };
}

Arm makeArm(String kind, long at) {
    return Arm { kind: kind, at: at, negative: false, text: "", names: [], condition: -1, body: [] };
}

Result<List<Stmt>> parseBody(mut ref Parser p) {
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

Result<Stmt> parseIf(mut ref Parser p) {
    mut Stmt s = makeStmt("if", here(ref p));
    while (true) {      // a loop, so that a long chain of `else if` does not nest
        mut Arm a = makeArm("if", here(ref p));
        take(mut ref p);
        a.condition = parseCondition(mut ref p)?;
        a.body = parseBody(mut ref p)?;
        add(mut ref s.arms, a);
        if (!accept(mut ref p, "else")) { return Ok(s); }
        if (!next(ref p, "if")) {
            mut Arm other = makeArm("else", here(ref p));
            other.body = parseBody(mut ref p)?;
            add(mut ref s.arms, other);
            return Ok(s);
        }
    }
}

Result<List<Stmt>> parseLoopBody(mut ref Parser p) {
    boolean in_switch = p.in_switch;
    p.in_switch = false;
    p.loops += 1;
    List<Stmt> body = parseBody(mut ref p)?;
    p.loops -= 1;
    p.in_switch = in_switch;
    return Ok(body);
}

Result<void> parseStep(mut ref Parser p, mut ref Stmt s) {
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

Result<Stmt> parseFor(mut ref Parser p) {
    String forms = "Write `for (int i = 0; i < n; i++)`, or `for (int x : list)` to go through a list.";
    mut Stmt s = makeStmt("each", here(ref p));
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
        if (next(ref p, "name") && peek(ref p, 1) != "name") {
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
        report(mut ref p.errors, p.tree.types[s.type].at, "bad-counter",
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

    add(mut ref p.counters, Name { text: copy(ref s.name), at: p.tokens[name].at });
    s.body = parseLoopBody(mut ref p)?;
    removeLast(mut ref p.counters);
    return Ok(s);
}

Result<List<Name>> parseBindings(mut ref Parser p) {
    mut List<Name> names = [];
    if (!accept(mut ref p, "(")) { return Ok(names); }
    while (true) {
        if (next(ref p, "ref") || next(ref p, "mut") || next(ref p, "&") || atDeclaration(ref p)) {
            fail(mut ref p, "bad-pattern", "Only names are written here, without types or marks.",
                 "Write `case Card(number) -> { ... }`. How the values are lent is decided by the `switch`.")?;
        }
        int t = expectName(mut ref p, "A name for the value was expected here.")?;
        add(mut ref names, Name { text: copy(ref p.tokens[t].text), at: p.tokens[t].at });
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

Result<Arm> parseArm(mut ref Parser p) {
    mut Arm a = makeArm("default", here(ref p));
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

Result<Stmt> parseSwitch(mut ref Parser p) {
    mut Stmt s = makeStmt("switch", here(ref p));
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
        Arm a = parseArm(mut ref p)?;
        if (other > 0) {
            report(mut ref p.errors, a.at, "bad-default", "`default` must be the last one.", "", "");
        }
        if (a.kind == "literal") { plain = true; }
        if (a.kind == "case") { cases = true; }
        if (a.kind == "default") { other = a.at; }
        add(mut ref s.arms, a);
    }
    take(mut ref p);
    p.in_switch = in_switch;
    if (cases && other > 0) {
        report(mut ref p.errors, other, "bad-default", "A `switch` on an enum has no `default`.",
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
    return k == "=" || k == "+=" || k == "-=" || k == "*=" || k == "/=" || k == "%=";
}

// A place is something with a name: a variable, or a field or item inside one.
boolean isPlace(ref Tree tree, int e) {
    mut int root = e;
    while (tree.exprs[root].kind == "field" || tree.exprs[root].kind == "index") { root = tree.exprs[root].left; }
    return tree.exprs[root].kind == "name";
}

Result<Stmt> parseDeclaration(mut ref Parser p) {
    mut Stmt s = makeStmt("declare", here(ref p));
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

Result<Stmt> parseStatement(mut ref Parser p) {
    int t = p.i;
    String k = peek(ref p, 0);
    long at = here(ref p);
    if (k == "if") { return parseIf(mut ref p); }
    if (k == "for") { return parseFor(mut ref p); }
    if (k == "switch") { return parseSwitch(mut ref p); }
    if (k == "while") {
        mut Stmt s = makeStmt("while", at);
        take(mut ref p);
        s.value = parseCondition(mut ref p)?;
        s.body = parseLoopBody(mut ref p)?;
        return Ok(s);
    }
    if (k == "return") {
        mut Stmt s = makeStmt("return", at);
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

    mut Stmt s = makeStmt("expr", at);
    s.value = parseExpr(mut ref p)?;
    if (isAssign(ref p.tokens[p.i].kind)) {
        if (!isPlace(ref p.tree, s.value)) {
            fail(mut ref p, "bad-assignment", "Only a variable, a field or an item can be assigned to.", "")?;
        }
        checkCounter(mut ref p, s.value);
        s.kind = "assign";
        s.op = peek(ref p, 0);
        take(mut ref p);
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

Result<List<Stmt>> parseBlock(mut ref Parser p) {
    enter(mut ref p)?;
    int open = expect(mut ref p, "{", "A `{` was expected here.", "")?;
    mut List<Stmt> block = [];
    while (!next(ref p, "}")) {
        if (next(ref p, "end")) {
            reportRelated(mut ref p.errors, here(ref p), "missing-brace",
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

Result<List<Param>> parseParams(mut ref Parser p) {     // after the `(`, up to and including the `)`
    mut List<Param> params = [];
    if (accept(mut ref p, ")")) { return Ok(params); }
    while (true) {
        long at = here(ref p);
        String mark = parseMark(mut ref p);
        int type = parseType(mut ref p, false)?;
        int name = expectName(mut ref p, "A name was expected after the type.")?;
        add(mut ref params, Param { mark: mark, at: at, type: type, name: copy(ref p.tokens[name].text) });
        if (!accept(mut ref p, ",")) { break; }
    }
    expectClose(mut ref p)?;
    return Ok(params);
}

Result<List<Param>> parseFields(mut ref Parser p) {
    mut List<Param> fields = [];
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
        add(mut ref fields, Param { mark: "", at: at, type: type, name: copy(ref p.tokens[name].text) });
    }
    return Ok(fields);
}

Result<List<EnumCase>> parseCases(mut ref Parser p) {
    mut List<EnumCase> cases = [];
    expect(mut ref p, "{", "A `{` was expected here.", "")?;
    while (true) {
        if (cases.length > 0 && next(ref p, "}")) { break; }        // the last `,` is optional
        int name = expectTypeName(mut ref p)?;
        mut List<Param> values = [];
        if (accept(mut ref p, "(")) {
            values = parseParams(mut ref p)?;
            if (values.length == 0) {
                complainAt(mut ref p, name, "empty-case", "A case without data has no parentheses.",
                           "Remove the `()`.");
            }
            for (ref Param v : values) {
                if (v.mark != "") {
                    report(mut ref p.errors, v.at, "stored-borrow",
                           "A case owns its values, so they have no mark.", "Remove the mark.", "");
                }
            }
        }
        add(mut ref cases, EnumCase {
            at: p.tokens[name].at, name: copy(ref p.tokens[name].text), values: values
        });
        if (!accept(mut ref p, ",")) { break; }
    }
    expect(mut ref p, "}", "A `,` or `}` was expected here.", "")?;
    return Ok(cases);
}

Result<Contract> parseContract(mut ref Parser p) {
    mut Contract c = Contract {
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

Result<void> parseFunction(mut ref Parser p, mut ref Decl d) {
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
    expect(mut ref p, "(", "A `(` was expected here.", "")?;
    d.params = parseParams(mut ref p)?;
    if (d.name == "main") {
        boolean plain = p.tree.types[d.result].name == "void";
        int inside = p.tree.types[d.result].first;
        boolean result = p.tree.types[d.result].name == "Result" && inside >= 0
            && p.tree.types[inside].name == "void";
        if (d.params.length > 0 || !(plain || result)) {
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

Result<Decl> parseDecl(mut ref Parser p) {
    mut Decl d = Decl {
        kind: "function", at: here(ref p), name: "", params: [], cases: [], result: -1, contracts: [], body: []
    };
    if (next(ref p, "struct") || next(ref p, "enum")) {
        d.kind = peek(ref p, 0);
        take(mut ref p);
        int name = expectTypeName(mut ref p)?;
        d.at = p.tokens[name].at;
        d.name = copy(ref p.tokens[name].text);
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
    if (!isPlainType(ref p, peek(ref p, 0)) && !next(ref p, "void") && !next(ref p, "type name") && !next(ref p, "name")) {
        fail(mut ref p, "expected-declaration", "Only a `struct`, an `enum` or a function can start here.",
             "Statements belong inside a function, such as `void main() { ... }`.")?;
    }
    parseFunction(mut ref p, mut ref d)?;
    return Ok(d);
}

void parse(mut ref Parser p) {
    while (!next(ref p, "end")) {
        int from = p.i;
        p.nest = 0;
        p.loops = 0;
        p.in_switch = false;
        p.no_struct = false;
        p.counters = [];
        switch (parseDecl(mut ref p)) {
            case Ok(d) -> { add(mut ref p.tree.decls, d); }
            case Fail(reported) -> { skipFrom(mut ref p, from, false); }
        }
    }
}

// ---- Types: a table in which each different type appears once, so equal types have equal numbers ----
// 0 none, 1 int, 2 long, 3 double, 4 byte, 5 boolean, 6 void, 7 String. The others follow as they are met.

struct TypeInfo {
    String kind;                // the name of a built-in type, or `struct` or `enum`
    int decl;                   // of a struct or an enum
    int a;                      // List<a>, Map<a, b>, Option<a>, Result<a>
    int b;
}

struct Types {
    List<TypeInfo> rows;
    Map<String, int> ids;
    List<int> written;          // what each type in the source is, or 0 if that is not known
    Map<int, boolean> boxed;    // answers already worked out
    Map<int, boolean> memory;
}

Types makeTypes(int written) {
    mut Types t = Types { rows: [], ids: Map {}, written: [], boxed: Map {}, memory: Map {} };
    for (String kind : split("unknown int long double byte boolean void String", " ")) {
        makeType(mut ref t, kind, -1, 0, 0);
    }
    for (int i = 0; i < written; i++) { add(mut ref t.written, 0); }
    return t;
}

int makeType(mut ref Types t, String kind, int decl, int a, int b) {
    String key = kind + " " + toString(decl) + " " + toString(a) + " " + toString(b);
    switch (ref t.ids[key]) {
        case Some(id) -> { return id; }
        case None -> { put(mut ref t.ids, key, t.rows.length); }
    }
    add(mut ref t.rows, TypeInfo { kind: kind, decl: decl, a: a, b: b });
    return t.rows.length - 1;
}

String kindOf(ref Types t, int id) { return copy(ref t.rows[id].kind); }
boolean isCopied(int id) { return id >= 1 && id <= 5; }
boolean isNumber(int id) { return id >= 1 && id <= 4; }

String typeName(ref Tree p, ref Types t, int id) {
    if (t.rows[id].decl >= 0) { return copy(ref p.decls[t.rows[id].decl].name); }
    if (id <= 7) { return copy(ref t.rows[id].kind); }
    mut String name = t.rows[id].kind + "<" + typeName(ref p, ref t, t.rows[id].a);
    if (t.rows[id].b > 0) { name += ", " + typeName(ref p, ref t, t.rows[id].b); }
    return name + ">";
}

// Enums, `Option` and `Result` all look the same through these.

int caseCount(ref Tree p, ref Types t, int id) {
    switch (ref t.rows[id].kind) {
        case "Option" -> { return 2; }
        case "Result" -> { return 2; }
        case "enum" -> { return p.decls[t.rows[id].decl].cases.length; }
        default -> { return 0; }
    }
}

String caseName(ref Tree p, ref Types t, int id, int which) {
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
int caseSize(ref Tree p, ref Types t, int id, int which) {
    if (t.rows[id].kind == "Option") { return which; }
    if (t.rows[id].kind == "Result") {
        if (which == 0 && t.rows[id].a == 6) { return 0; }
        return 1;
    }
    return p.decls[t.rows[id].decl].cases[which].values.length;
}

int caseValue(ref Tree p, ref Types t, int id, int which, int n) {
    if (t.rows[id].kind == "Option") { return t.rows[id].a; }
    if (t.rows[id].kind == "Result") {
        if (which == 1) { return 7; }
        return t.rows[id].a;
    }
    return t.written[p.decls[t.rows[id].decl].cases[which].values[n].type];
}

int findCase(ref Tree p, ref Types t, int id, ref String name) {
    for (int i = 0; i < caseCount(ref p, ref t, id); i++) {
        if (caseName(ref p, ref t, id, i) == name) { return i; }
    }
    return -1;
}

// The types whose values are stored directly inside a value of this type.
List<int> inside(ref Tree p, ref Types t, int id) {
    mut List<int> found = [];
    if (t.rows[id].kind == "struct") {
        for (ref Param f : p.decls[t.rows[id].decl].params) { add(mut ref found, t.written[f.type]); }
    }
    for (int i = 0; i < caseCount(ref p, ref t, id); i++) {
        for (int n = 0; n < caseSize(ref p, ref t, id, i); n++) {
            add(mut ref found, caseValue(ref p, ref t, id, i, n));
        }
    }
    return found;
}

// An enum that contains itself keeps its values in a block of memory of their own.
boolean isBoxed(ref Tree p, mut ref Types t, int id) {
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

boolean holdsMemory(ref Tree p, mut ref Types t, int id) {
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
Option<String> wholeLiteral(ref Tree p, int e) {
    if (p.exprs[e].kind == "unary" && p.exprs[e].op == "-") {
        int left = p.exprs[e].left;
        if (p.exprs[left].kind == "literal" && p.exprs[left].op == "whole number") {
            return Some("-" + withoutMarks(ref p.exprs[left].text));
        }
        return None;
    }
    if (p.exprs[e].kind == "literal" && p.exprs[e].op == "whole number") {
        return Some(withoutMarks(ref p.exprs[e].text));
    }
    return None;
}

boolean isWholeLiteral(ref Tree p, int e) {
    switch (wholeLiteral(ref p, e)) {
        case Some(digits) -> { return true; }
        case None -> { return false; }
    }
}

// Does the whole number written as `digits` fit in the number type?
boolean literalFits(ref String digits, int type) {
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

// ---- Checker ----
// Checks types, ownership and contracts. It visits every expression in the order in which the
// generated code will evaluate it, because its idea of what has been moved depends on that order.

struct Var {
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
struct Place { int variable; List<String> fields; }

struct Loan {
    Place place;
    String kind;                // `read`: it may be read. `argument`: `mut ref` in a call whose arguments are
    int call;                   // still being worked out, so it may be read. `change`: it may not be used
    long at;
}

struct State {                  // what is known at one point of a function
    boolean reached;
    List<long> moved;           // for each variable
}

struct Loop {
    State leave;                // joined from every `break`
    State again;                // and from every `continue`
}

struct Todo { int call; int to; }

struct Checker {
    Types types;
    Errors errors;
    List<int> expr_type;        // the type of each expression
    List<int> expr_to;          // the wider number type that it is converted to, or 0
    Map<int, boolean> bad;      // calls that were already reported
    Map<String, int> functions;
    Map<String, int> structs;
    Map<String, int> enums;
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
}

Checker makeChecker(ref Tree p) {
    mut Checker c = Checker {
        types: makeTypes(p.types.length), errors: Errors { list: [], budget: 5_000_000 }, expr_type: [], expr_to: [], bad: Map {},
        functions: Map {}, structs: Map {}, enums: Map {}, vars: [], loans: [], calls: 0, reached: true,
        in_contract: false, loops: [], current: -1, todos: [], acts: [], callees: [], trusted: 0
    };
    for (int i = 0; i < p.exprs.length; i++) {
        add(mut ref c.expr_type, 0);
        add(mut ref c.expr_to, 0);
    }
    for (int i = 0; i < p.decls.length; i++) {
        String name = copy(ref p.decls[i].name);
        add(mut ref c.acts, false);
        add(mut ref c.callees, []);
        if (p.decls[i].kind == "function") {
            if (!has(ref c.functions, ref name)) { put(mut ref c.functions, name, i); }
        } else if (p.decls[i].kind == "struct") {
            if (!has(ref c.structs, ref name)) { put(mut ref c.structs, name, i); }
        } else if (!has(ref c.enums, ref name)) {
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

void checkArgument(ref Tree p, mut ref Errors errors, ref Item arg, ref String wanted, long declared) {
    boolean named = isPlace(ref p, arg.value);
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
    } else {
        return;
    }
    reportRelated(mut ref errors, arg.at, ref code, ref message, ref fix, "", declared);
}

String letterOf(ref String mark) {
    if (mark == "ref") { return "r"; }
    if (mark == "mut ref") { return "m"; }
    return "v";
}

// The operations that only the runtime can name: the types of their arguments and of their result.
// `l` long, `i` int, `d` double, `b` boolean, `v` nothing, and `x` lends anything.
String rawForm(ref String name) {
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
        case "$handler" -> { return ">l"; }
        default -> { return ""; }
    }
}

int rawType(ref String letter) {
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
int calledFunction(ref Tree p, ref Checker c, int e) {
    if (e < c.trusted && slice(ref p.exprs[e].text, 0, 1) != "$") { return -1; }
    return orElse(get(ref c.functions, ref p.exprs[e].text), -1);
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

void checkCalls(ref Tree p, mut ref Checker c, mut ref Errors errors) {
    Map<String, String> builtins = builtinMarks();
    for (int k = p.calls.length - 1; k >= 0; k--) {
        int e = p.calls[k];
        mut List<String> marks = [];
        mut List<long> declared = [];
        mut long at = 0;
        int f = calledFunction(ref p, ref c, e);
        if (f >= 0) {
            at = p.decls[f].at;
            for (ref Param param : p.decls[f].params) {
                add(mut ref marks, letterOf(ref param.mark));
                add(mut ref declared, param.at);
            }
        } else {
            switch (marksOf(ref builtins, ref p.exprs[e].text)) {
                case Some(letters) -> { marks = chars(ref letters); }
                case None -> {
                    put(mut ref c.bad, e, true);
                    report(mut ref errors, p.exprs[e].at, "unknown-function", "There is no function with this name.",
                           "Declare it, or use a built-in function.", ref p.exprs[e].text);
                    mut List<String> names = keys(ref c.functions);
                    for (String name : keys(ref builtins)) { add(mut ref names, name); }
                    suggest(mut ref errors, p.exprs[e].at, ref p.exprs[e].text, ref names);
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
            reportRelated(mut ref errors, p.exprs[e].at, "wrong-argument-count",
                          "This call does not have the number of arguments that the function takes.", "",
                          ref p.exprs[e].text, at);
        }
    }
}

// ---- Variables and scopes ----

int findVar(ref Checker c, ref String name) {
    for (int i = c.vars.length - 1; i >= 0; i--) {
        if (c.vars[i].name == name) { return i; }
    }
    return -1;
}

void declare(mut ref Checker c, ref String name, long at, int type, boolean can_change, boolean borrowed) {
    int old = findVar(ref c, ref name);
    if (old >= 0) {
        reportRelated(mut ref c.errors, at, "repeated-name", "A variable with this name is still in use.",
                      "Choose another name.", ref name, c.vars[old].at);
    }
    add(mut ref c.vars, Var {
        name: copy(ref name), at: at, type: type, can_change: can_change, borrowed: borrowed, used: false,
        moved: 0, ever_moved: 0
    });
}

void useLastVar(mut ref Checker c) { c.vars[c.vars.length - 1].used = true; }

// Ends a scope: forgets the variables after the first `n`.
void endScope(mut ref Checker c, int n) {
    for (int i = n; i < c.vars.length; i++) {
        if (!c.vars[i].used && !c.vars[i].borrowed && kindOf(ref c.types, c.vars[i].type) == "Result") {
            report(mut ref c.errors, c.vars[i].at, "unused-result",
                   "This `Result` is never looked at, so a failure would be lost.", "Use `?` or a `switch`.",
                   ref c.vars[i].name);
        }
    }
    while (c.vars.length > n) { removeLast(mut ref c.vars); }
}

void endLoans(mut ref Checker c, int n) {
    while (c.loans.length > n) { removeLast(mut ref c.loans); }
}

// ---- States ----

State save(ref Checker c) {
    mut List<long> moved = [];
    for (ref Var v : c.vars) { add(mut ref moved, v.moved); }
    return State { reached: c.reached, moved: moved };
}

State unreached(ref Checker c) {
    mut State s = save(ref c);
    s.reached = false;
    return s;
}

void restore(mut ref Checker c, ref State s) {
    c.reached = s.reached;
    for (int i = 0; i < s.moved.length && i < c.vars.length; i++) { c.vars[i].moved = s.moved[i]; }
}

// Adds the state `now` to `s`: a variable that was moved on one way here counts as moved.
void joinStates(mut ref State s, ref State now) {
    if (!now.reached) { return; }
    for (int i = 0; i < s.moved.length; i++) {
        if (!s.reached || s.moved[i] == 0) { s.moved[i] = now.moved[i]; }
    }
    s.reached = true;
}

// ---- Places and loans ----

Place placeOf(ref Tree p, ref Checker c, int e) {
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

void lend(ref Tree p, mut ref Checker c, int e, String kind, int call) {
    if (!isPlace(ref p, e)) { return; }
    Place place = placeOf(ref p, ref c, e);
    if (place.variable >= 0) {
        add(mut ref c.loans, Loan { place: place, kind: kind, call: call, at: p.exprs[e].at });
    }
}

long startOf(ref Tree p, int e) {
    mut int root = e;
    while (p.exprs[root].kind == "field" || p.exprs[root].kind == "index") { root = p.exprs[root].left; }
    return p.exprs[root].at;
}

// Checks that the place `e` may be used in this way now: `read`, `change`, `move`, `lend` or `lend to change`.
void use(ref Tree p, mut ref Checker c, int e, ref String access, int call) {
    Place place = placeOf(ref p, ref c, e);
    int v = place.variable;
    if (v < 0) { return; }
    long at = startOf(ref p, e);
    if (c.vars[v].moved > 0) {
        reportRelated(mut ref c.errors, at, "used-after-move",
                      "This value was given away, so it cannot be used here.",
                      "Lend it with `ref` where it was given away, or give away a `copy(ref ...)`.",
                      ref c.vars[v].name, c.vars[v].moved);
        return;
    }
    if (access == "change" || access == "lend to change") {
        if (c.in_contract) {
            report(mut ref c.errors, at, "contract-changes", "A contract cannot change anything.", "",
                   ref c.vars[v].name);
            return;
        }
        if (p.exprs[e].kind == "field" && kindOf(ref c.types, c.expr_type[p.exprs[e].left]) != "struct") {
            report(mut ref c.errors, p.exprs[e].at, "bad-assignment", "`length` cannot be changed like this.",
                   "Use functions such as `add` and `removeLast`.", "");
            return;
        }
        if (!c.vars[v].can_change) {
            mut String fix = "Declare it with `mut`.";
            if (c.vars[v].borrowed) { fix = "It was lent only to be read. Lend it with `mut ref` instead."; }
            reportRelated(mut ref c.errors, at, "not-mutable", "This variable cannot change.", ref fix,
                          ref c.vars[v].name, c.vars[v].at);
            return;
        }
    }
    for (int i = c.loans.length - 1; i >= 0; i--) {
        if (!overlap(ref c.loans[i].place, ref place)) { continue; }
        if (c.loans[i].kind == "read" && (access == "read" || access == "lend")) { continue; }
        if (c.loans[i].kind == "argument"
            && (access == "read" || (access == "lend" && c.loans[i].call != call))) { continue; }
        reportRelated(mut ref c.errors, at, "still-lent",
                      "This is still lent to a loop, a `switch`, or another part of this statement.",
                      "Use it before or after that, or use a copy.", ref c.vars[v].name, c.loans[i].at);
        return;
    }
    if (access == "move") {
        if (c.in_contract) {
            report(mut ref c.errors, at, "contract-changes", "A contract cannot take a value away.",
                   "Lend it with `ref`.", ref c.vars[v].name);
        }
        c.vars[v].moved = at;
        c.vars[v].ever_moved = at;
    }
}

// ---- Resolving and comparing types ----

// The number of a type written in the source, or 0 after reporting why there is none.
int resolve(ref Tree p, mut ref Checker c, int node) {
    if (node < 0) { return 0; }
    if (c.types.written[node] > 0) { return c.types.written[node]; }
    int id = resolveNew(ref p, mut ref c, node);
    c.types.written[node] = id;
    return id;
}

int resolveNew(ref Tree p, mut ref Checker c, int node) {
    String name = copy(ref p.types[node].name);
    long at = p.types[node].at;
    switch (ref name) {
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
        report(mut ref c.errors, at, "too-many-types", "This program has too many types.", "", "");
        return 0;
    }
    if (p.types[node].first >= 0) {
        int a = resolve(ref p, mut ref c, p.types[node].first);
        int b = resolve(ref p, mut ref c, p.types[node].second);
        boolean two = p.types[node].second >= 0;
        if (a == 0 || (two && b == 0)) { return 0; }
        if (two && !(isCopied(a) && a != 3) && a != 7) {
            reportTypes(mut ref c.errors, p.types[p.types[node].first].at, "bad-key-type",
                        "This type cannot be the key of a map.",
                        "Use `int`, `long`, `byte`, `boolean` or `String`.", "", typeName(ref p, ref c.types, a));
            return 0;
        }
        return makeType(mut ref c.types, name, -1, a, b);
    }
    int d = orElse(get(ref c.structs, ref name), -1);
    if (d >= 0) { return makeType(mut ref c.types, "struct", d, 0, 0); }
    int d2 = orElse(get(ref c.enums, ref name), -1);
    if (d2 >= 0) { return makeType(mut ref c.types, "enum", d2, 0, 0); }
    report(mut ref c.errors, at, "unknown-type", "There is no type with this name.",
           "Declare it, or check the spelling.", ref name);
    mut List<String> names = ["int", "long", "double", "byte", "boolean", "String", "List", "Map", "Option", "Result"];
    for (String other : keys(ref c.structs)) { add(mut ref names, other); }
    for (String other : keys(ref c.enums)) { add(mut ref names, other); }
    suggest(mut ref c.errors, at, ref name, ref names);
    return 0;
}

String mismatchFix(ref Types t, int want, int found) {
    if (isNumber(want) && isNumber(found)) {
        if (want == 1) { return "Convert it with `toInt(...)`."; }
        if (want == 2) { return "Convert it with `toLong(...)`."; }
        if (want == 3) { return "Convert it with `toDouble(...)`."; }
        return "Convert it with `toByte(...)`.";
    }
    if (want == 7 && isCopied(found)) { return "Convert it with `toString(...)`."; }
    if (isNumber(want) && found == 7) { return "Convert it with `parseInt(...)` or similar."; }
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

void mismatch(ref Tree p, mut ref Checker c, long at, int want, int found) {
    reportTypes(mut ref c.errors, at, "type-mismatch", "This value has the wrong type.",
                mismatchFix(ref c.types, want, found), typeName(ref p, ref c.types, want),
                typeName(ref p, ref c.types, found));
}

void wrongType(ref Tree p, mut ref Checker c, long at, int want, ref String found) {
    reportTypes(mut ref c.errors, at, "type-mismatch", "This value has the wrong type.", "",
                typeName(ref p, ref c.types, want), ref found);
}

boolean widens(int from, int to) {
    return (from == 4 && (to == 1 || to == 2 || to == 3)) || (from == 1 && (to == 2 || to == 3));
}

// Makes the value of `e` fit the wanted type, or reports why it does not.
void fit(ref Tree p, mut ref Checker c, int e, int want) {
    int type = c.expr_type[e];
    if (type == 0 || want == 0 || type == want) { return; }
    if (isNumber(want)) {
        switch (wholeLiteral(ref p, e)) {
            case Some(digits) -> {
                if (literalFits(ref digits, want)) {
                    c.expr_type[e] = want;
                } else {
                    reportTypes(mut ref c.errors, p.exprs[e].at, "does-not-fit",
                                "This number is out of range for its type.", "",
                                typeName(ref p, ref c.types, want), ref digits);
                }
                return;
            }
            case None -> { }
        }
    }
    if (widens(type, want)) { c.expr_to[e] = want; } else { mismatch(ref p, mut ref c, p.exprs[e].at, want, type); }
}

int valueType(ref Checker c, int e) {
    if (c.expr_to[e] > 0) { return c.expr_to[e]; }
    return c.expr_type[e];
}

int checkValue(ref Tree p, mut ref Checker c, int e, int want) {
    checkExpr(ref p, mut ref c, e, want, true);
    fit(ref p, mut ref c, e, want);
    return valueType(ref c, e);
}

// Looks at a value without taking it, as operators do.
int look(ref Tree p, mut ref Checker c, int e, int want) {
    checkExpr(ref p, mut ref c, e, want, false);
    fit(ref p, mut ref c, e, want);
    return valueType(ref c, e);
}

// ---- Expressions ----

int setType(mut ref Checker c, int e, int type) {
    c.expr_type[e] = type;
    return type;
}

boolean isStored(ref Tree p, int e) {
    return p.exprs[e].kind == "name" || p.exprs[e].kind == "field" || p.exprs[e].kind == "index";
}

List<String> fieldNames(ref Tree p, int decl) {
    mut List<String> names = [];
    for (ref Param f : p.decls[decl].params) { add(mut ref names, copy(ref f.name)); }
    return names;
}

void suggestCase(ref Tree p, mut ref Checker c, long at, int type, ref String name) {
    mut List<String> names = [];
    for (int i = 0; i < caseCount(ref p, ref c.types, type); i++) {
        add(mut ref names, caseName(ref p, ref c.types, type, i));
    }
    suggest(mut ref c.errors, at, ref name, ref names);
}

// Finds the type of a place, without using it yet. `in_switch` allows `map[key]`.
int checkPlace(ref Tree p, mut ref Checker c, int e, boolean in_switch) {
    long at = p.exprs[e].at;
    int left = p.exprs[e].left;
    if (p.exprs[e].kind == "name") {
        int v = findVar(ref c, ref p.exprs[e].text);
        if (v < 0) {
            report(mut ref c.errors, at, "unknown-name", "There is no variable with this name here.",
                   "Declare it first, or check the spelling.", ref p.exprs[e].text);
            mut List<String> names = [];
            for (ref Var other : c.vars) { add(mut ref names, copy(ref other.name)); }
            suggest(mut ref c.errors, at, ref p.exprs[e].text, ref names);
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
    String kind = kindOf(ref c.types, base);
    if (p.exprs[e].kind == "field") {
        if (base == 0) { return 0; }
        if (kind == "struct") {
            for (ref Param f : p.decls[c.types.rows[base].decl].params) {
                if (f.name == p.exprs[e].text) { return setType(mut ref c, e, c.types.written[f.type]); }
            }
        }
        if (p.exprs[e].text == "$length" && base == 7) { return setType(mut ref c, e, 1); }
        if (p.exprs[e].text == "length") {
            if (kind == "List" || kind == "Map") { return setType(mut ref c, e, 1); }
            if (base == 7) {
                report(mut ref c.errors, at, "habit-length", "A `String` has no `length`.",
                       "Write `countBytes(ref text)` or `countChars(ref text)`.", "");
                return 0;
            }
        }
        reportTypes(mut ref c.errors, at, "unknown-field", "This value has no field with this name.", "", "",
                    typeName(ref p, ref c.types, base));
        if (kind == "struct") {
            List<String> names = fieldNames(ref p, c.types.rows[base].decl);
            suggest(mut ref c.errors, at, ref p.exprs[e].text, ref names);
        }
        return 0;
    }
    // Working out the position must not change the list that it belongs to.
    int loans = c.loans.length;
    int right = p.exprs[e].right;
    lend(ref p, mut ref c, left, "read", 0);
    if (kind == "Map") {
        look(ref p, mut ref c, right, c.types.rows[base].a);
        endLoans(mut ref c, loans);
        if (in_switch) {
            int option = makeType(mut ref c.types, "Option", -1, c.types.rows[base].b, 0);
            return setType(mut ref c, e, option);
        }
        report(mut ref c.errors, at, "map-index", "`map[key]` can be written only in `switch (ref ...)`.",
               "Use `get(ref map, key)` to read, or `put(mut ref map, key, value)` to store.", "");
        return 0;
    }
    checkValue(ref p, mut ref c, right, 1);
    endLoans(mut ref c, loans);
    if (kind == "List") { return setType(mut ref c, e, c.types.rows[base].a); }
    if (base > 0) {
        mut String fix = "";
        if (base == 7) { fix = "Use `chars` or `slice` for parts of a text."; }
        reportTypes(mut ref c.errors, at, "not-a-list", "Only a list or a map has items.", ref fix, "",
                    typeName(ref p, ref c.types, base));
    }
    return 0;
}

int binaryNumbers(ref Tree p, mut ref Checker c, int e, int l, int r) {
    int left = p.exprs[e].left;
    int right = p.exprs[e].right;
    mut int wide = 1;
    if (l == 3 || r == 3) { wide = 3; } else if (l == 2 || r == 2) { wide = 2; }
    if (wide == 3 && ((l == 2 && !isWholeLiteral(ref p, left)) || (r == 2 && !isWholeLiteral(ref p, right)))) {
        report(mut ref c.errors, p.exprs[e].at, "mixed-numbers",
               "A `long` does not become a `double` automatically.", "Convert it with `toDouble(...)`.", "");
        return 0;
    }
    fit(ref p, mut ref c, left, wide);
    fit(ref p, mut ref c, right, wide);
    return wide;
}

boolean isPlainEnum(ref Tree p, ref Types t, int id) {
    if (t.rows[id].kind != "enum") { return false; }
    for (int i = 0; i < caseCount(ref p, ref t, id); i++) {
        if (caseSize(ref p, ref t, id, i) > 0) { return false; }
    }
    return true;
}

int checkBinary(ref Tree p, mut ref Checker c, int e) {
    int left = p.exprs[e].left;
    int right = p.exprs[e].right;
    long at = p.exprs[e].at;
    String op = copy(ref p.exprs[e].op);
    if (op == "&&" || op == "||") {
        checkValue(ref p, mut ref c, left, 5);
        mut State before = save(ref c);
        checkValue(ref p, mut ref c, right, 5);
        joinStates(mut ref before, save(ref c));
        restore(mut ref c, ref before);
        return 5;
    }
    int l = look(ref p, mut ref c, left, 0);
    int loans = c.loans.length;
    if (l > 0 && !isCopied(l)) { lend(ref p, mut ref c, left, "read", 0); }
    int r = look(ref p, mut ref c, right, 0);
    endLoans(mut ref c, loans);
    boolean equality = op == "==" || op == "!=";
    boolean compares = equality || op == "<" || op == "<=" || op == ">" || op == ">=";
    mut int result = 0;
    if (compares) { result = 5; }
    if (l == 0 || r == 0) { return result; }
    if (isNumber(l) && isNumber(r)) {
        int wide = binaryNumbers(ref p, mut ref c, e, l, r);
        if (compares) { return 5; }
        return wide;
    }
    if (l == 7 && r == 7 && (compares || op == "+")) {
        if (compares) { return 5; }
        return 7;
    }
    if (equality && l == r) {
        if (l == 5 || isPlainEnum(ref p, ref c.types, l)) { return 5; }
        mut String fix = "Compare their parts.";
        if (caseCount(ref p, ref c.types, l) > 0) { fix = "Use a `switch`."; }
        reportTypes(mut ref c.errors, at, "cannot-compare", "Values of this type cannot be compared.", ref fix, "",
                    typeName(ref p, ref c.types, l));
        return 5;
    }
    if (op == "+" && (l == 7 || r == 7)) {
        reportTypes(mut ref c.errors, at, "mixed-text", "Text can only be joined with text.",
                    "Convert the other value with `toString(...)`.", typeName(ref p, ref c.types, l),
                    typeName(ref p, ref c.types, r));
        return 7;
    }
    reportTypes(mut ref c.errors, at, "wrong-operands", "This operator does not work on these values.", "",
                typeName(ref p, ref c.types, l), typeName(ref p, ref c.types, r));
    return result;
}

void checkItems(ref Tree p, mut ref Checker c, int e) {
    for (ref Item i : p.exprs[e].items) { checkValue(ref p, mut ref c, i.value, 0); }
}

int checkStruct(ref Tree p, mut ref Checker c, int e, int want) {
    long at = p.exprs[e].at;
    if (p.exprs[e].text == "Map") {
        if (p.exprs[e].items.length > 0) {
            report(mut ref c.errors, at, "bad-map", "A map starts empty.", "Write `Map {}`, and then use `put`.", "");
        }
        if (c.types.rows[want].kind == "Map") { return want; }
        if (want > 0) {
            wrongType(ref p, mut ref c, at, want, "Map");
        } else {
            report(mut ref c.errors, at, "needs-type", "The types of this map are not known here.",
                   "Put it in a variable first: `mut Map<String, int> m = Map {};`.", "");
        }
        return 0;
    }
    int d = orElse(get(ref c.structs, ref p.exprs[e].text), -1);
    if (d < 0) {
        report(mut ref c.errors, at, "unknown-type", "There is no struct with this name.",
               "Declare it, or check the spelling.", ref p.exprs[e].text);
        suggest(mut ref c.errors, at, ref p.exprs[e].text, keys(ref c.structs));
        checkItems(ref p, mut ref c, e);
        return 0;
    }
    for (ref Item i : p.exprs[e].items) {
        mut int type = -1;
        for (ref Param f : p.decls[d].params) {
            if (f.name == i.name && type < 0) { type = c.types.written[f.type]; }
        }
        if (type < 0) {
            reportRelated(mut ref c.errors, i.at, "unknown-field", "This struct has no field with this name.", "",
                          ref i.name, p.decls[d].at);
            suggest(mut ref c.errors, i.at, ref i.name, fieldNames(ref p, d));
            type = 0;
        }
        checkValue(ref p, mut ref c, i.value, type);
    }
    for (ref Param f : p.decls[d].params) {
        mut boolean given = false;
        for (ref Item i : p.exprs[e].items) {
            if (i.name == f.name) { given = true; }
        }
        if (!given) {
            reportRelated(mut ref c.errors, at, "missing-field", "Every field of a struct needs a value.", "",
                          ref f.name, f.at);
            break;
        }
    }
    return makeType(mut ref c.types, "struct", d, 0, 0);
}

int checkCase(ref Tree p, mut ref Checker c, int e, int want) {
    long at = p.exprs[e].at;
    String name = copy(ref p.exprs[e].text);
    String owner = copy(ref p.exprs[e].owner);
    int count = p.exprs[e].items.length;
    mut int type = 0;
    if (owner == "" && isBuiltinCase(ref name)) {
        mut String kind = "Option";
        if (name == "Ok" || name == "Fail") { kind = "Result"; }
        if (c.types.rows[want].kind == kind) {
            type = want;
        } else if ((name == "Some" || name == "Ok") && count == 1) {
            int a = checkValue(ref p, mut ref c, p.exprs[e].items[0].value, 0);
            if (a == 0) { return 0; }
            return makeType(mut ref c.types, kind, -1, a, 0);
        } else {
            if (want > 0) {
                wrongType(ref p, mut ref c, at, want, ref name);
            } else {
                report(mut ref c.errors, at, "needs-type", "The type of this value is not known here.",
                       "Put it in a variable first, such as `Option<int> x = None;`.", ref name);
            }
            checkItems(ref p, mut ref c, e);
            return 0;
        }
    } else {
        int d = orElse(get(ref c.enums, ref owner), -1);
        if (d < 0) {
            if (owner != "") {
                report(mut ref c.errors, at, "unknown-type", "There is no enum with this name.",
                       "Check the spelling.", ref owner);
                suggest(mut ref c.errors, at, ref owner, keys(ref c.enums));
            } else {
                report(mut ref c.errors, at, "bad-case", "A case is written with the name of its enum.",
                       "Write `Payment.Card(...)`.", ref name);
            }
            checkItems(ref p, mut ref c, e);
            return 0;
        }
        type = makeType(mut ref c.types, "enum", d, 0, 0);
    }
    int which = findCase(ref p, ref c.types, type, ref name);
    mut int size = 0;
    if (which < 0) {
        reportTypes(mut ref c.errors, at, "unknown-case", "This enum has no case with this name.", "",
                    typeName(ref p, ref c.types, type), ref name);
        suggestCase(ref p, mut ref c, at, type, ref name);
    } else {
        size = caseSize(ref p, ref c.types, type, which);
    }
    for (int n = 0; n < count; n++) {
        mut int value = 0;
        if (n < size) { value = caseValue(ref p, ref c.types, type, which, n); }
        checkValue(ref p, mut ref c, p.exprs[e].items[n].value, value);
    }
    if (which >= 0 && count != size) {
        report(mut ref c.errors, at, "wrong-value-count", "This case carries another number of values.", "",
               ref name);
    }
    return type;
}

// An argument that a function borrows with the mark `wanted`. It stays lent until the call.
int checkLent(ref Tree p, mut ref Checker c, int e, ref String mark, int want, ref String wanted, int call) {
    if (!isPlace(ref p, e)) { return look(ref p, mut ref c, e, want); }
    int type = checkPlace(ref p, mut ref c, e, false);
    if (type > 0 && mark == wanted) {
        if (wanted == "ref") {
            use(ref p, mut ref c, e, "lend", call);
            lend(ref p, mut ref c, e, "read", call);
        } else {
            use(ref p, mut ref c, e, "lend to change", call);
            lend(ref p, mut ref c, e, "argument", call);
        }
    }
    if (type > 0 && want > 0 && type != want) { mismatch(ref p, mut ref c, p.exprs[e].at, want, type); }
    return type;
}

// An argument that is only looked at: text is lent with `ref`, and numbers are written without it.
int checkSeen(ref Tree p, mut ref Checker c, ref Item a, int want, int call) {
    if (!isPlace(ref p, a.value)) { return look(ref p, mut ref c, a.value, want); }
    int type = checkPlace(ref p, mut ref c, a.value, false);
    if (type == 0) { return 0; }
    if (isCopied(type)) {
        if (a.mark != "") {
            report(mut ref c.errors, a.at, "ref-not-needed", "Numbers and booleans are read without a mark.",
                   "Remove the `ref`.", "");
        }
        use(ref p, mut ref c, a.value, "read", 0);
        fit(ref p, mut ref c, a.value, want);
        return valueType(ref c, a.value);
    }
    if (a.mark == "") {
        report(mut ref c.errors, a.at, "missing-mark", "This function borrows its argument to read it.",
               "Write `ref` before it.", "");
        return checkLent(ref p, mut ref c, a.value, "ref", want, "ref", call);
    }
    return checkLent(ref p, mut ref c, a.value, ref a.mark, want, "ref", call);
}

void wrongArgument(ref Tree p, mut ref Checker c, int e, ref String wanted, int found) {
    if (found > 0) {
        reportTypes(mut ref c.errors, p.exprs[e].at, "type-mismatch",
                    "This function does not work on values of this type.", "", ref wanted,
                    typeName(ref p, ref c.types, found));
    }
}

// Checks argument `n` of a call to a built-in function that takes the value itself.
int argument(ref Tree p, mut ref Checker c, int e, int n, int want) {
    return checkValue(ref p, mut ref c, p.exprs[e].items[n].value, want);
}

// The same for one that it borrows.
int lent(ref Tree p, mut ref Checker c, int e, int n, int want, ref String mark, int call) {
    return checkLent(ref p, mut ref c, p.exprs[e].items[n].value, ref p.exprs[e].items[n].mark, want, ref mark, call);
}

int checkListCall(ref Tree p, mut ref Checker c, int e, ref String f, int call) {
    mut int t = lent(ref p, mut ref c, e, 0, 0, "mut ref", call);
    if (kindOf(ref c.types, t) != "List") {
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
        return makeType(mut ref c.types, "Option", -1, item, 0);
    }
    if (f == "sort") {
        if (item != 0 && item != 7 && !isNumber(item)) {
            reportTypes(mut ref c.errors, p.exprs[e].at, "cannot-sort", "Only numbers and `String` can be sorted.",
                        "Sort with a loop that calls `swap`.", "", typeName(ref p, ref c.types, item));
        }
        return 6;
    }
    argument(ref p, mut ref c, e, 1, 1);
    if (f == "removeAt") { return item; }
    if (f == "swap") { argument(ref p, mut ref c, e, 2, 1); } else { argument(ref p, mut ref c, e, 2, item); }
    return 6;
}

int checkMapCall(ref Tree p, mut ref Checker c, int e, ref String f, int call) {
    mut String mark = "ref";
    if (f == "put" || f == "remove") { mark = "mut ref"; }
    mut int t = lent(ref p, mut ref c, e, 0, 0, ref mark, call);
    if (kindOf(ref c.types, t) != "Map") {
        wrongArgument(ref p, mut ref c, p.exprs[e].items[0].value, "a map", t);
        t = 0;
    }
    int key = c.types.rows[t].a;
    int value = c.types.rows[t].b;
    if (f == "keys") {
        if (key == 0) { return 0; }
        return makeType(mut ref c.types, "List", -1, key, 0);
    }
    if (f == "put") {
        argument(ref p, mut ref c, e, 1, key);
        argument(ref p, mut ref c, e, 2, value);
        return 6;
    }
    checkSeen(ref p, mut ref c, ref p.exprs[e].items[1], key, call);
    if (f == "has") { return 5; }
    if (value == 0) { return 0; }
    return makeType(mut ref c.types, "Option", -1, value, 0);
}

int checkOptionCall(ref Tree p, mut ref Checker c, int e, ref String f, int call) {
    mut int t = argument(ref p, mut ref c, e, 0, 0);
    if (kindOf(ref c.types, t) != "Option") {
        wrongArgument(ref p, mut ref c, p.exprs[e].items[0].value, "an Option", t);
        t = 0;
    }
    int value = c.types.rows[t].a;
    if (f == "orElse") {
        argument(ref p, mut ref c, e, 1, value);
        return value;
    }
    lent(ref p, mut ref c, e, 1, 7, "ref", call);
    if (f == "orFail" && value > 0) { return makeType(mut ref c.types, "Result", -1, value, 0); }
    return value;
}

// Every built-in function that reads text, and nothing else.
int checkTextCall(ref Tree p, mut ref Checker c, int e, ref String f, int call) {
    int bytes = makeType(mut ref c.types, "List", -1, 4, 0);
    int texts = makeType(mut ref c.types, "List", -1, 7, 0);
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
        case "find" -> { return makeType(mut ref c.types, "Option", -1, 1, 0); }
        case "fromBytes" -> { return makeType(mut ref c.types, "Result", -1, 7, 0); }
        case "parseInt" -> { return makeType(mut ref c.types, "Result", -1, 1, 0); }
        case "parseLong" -> { return makeType(mut ref c.types, "Result", -1, 2, 0); }
        default -> { return makeType(mut ref c.types, "Result", -1, 3, 0); }
    }
}

int checkBuiltin(ref Tree p, mut ref Checker c, int e, int call) {
    String f = copy(ref p.exprs[e].text);
    String form = rawForm(ref f);
    if (form != "") {
        List<String> parts = split(ref form, ">");
        List<String> letters = chars(ref parts[0]);
        for (int i = 0; i < letters.length; i++) {
            if (letters[i] == "x") {
                checkLent(ref p, mut ref c, p.exprs[e].items[i].value, "ref", 0, "ref", call);
            } else {
                argument(ref p, mut ref c, e, i, rawType(ref letters[i]));
            }
        }
        return rawType(ref parts[1]);
    }
    if (f == "readInput") { return makeType(mut ref c.types, "Result", -1, 7, 0); }
    if (f == "readBytes") {
        int bytes = makeType(mut ref c.types, "List", -1, 4, 0);
        return makeType(mut ref c.types, "Result", -1, bytes, 0);
    }
    if (f == "print") {
        int t = checkSeen(ref p, mut ref c, ref p.exprs[e].items[0], 0, call);
        if (!isCopied(t) && t != 7) {
            wrongArgument(ref p, mut ref c, p.exprs[e].items[0].value, "a number, a boolean or a String", t);
        }
        return 6;
    }
    if (f == "writeBytes") {
        int bytes = makeType(mut ref c.types, "List", -1, 4, 0);
        lent(ref p, mut ref c, e, 0, bytes, "ref", call);
        return 6;
    }
    if (f == "toString") {
        int t = argument(ref p, mut ref c, e, 0, 0);
        if (!isCopied(t)) {
            wrongArgument(ref p, mut ref c, p.exprs[e].items[0].value, "a number or a boolean", t);
        }
        return 7;
    }
    if (f == "toInt" || f == "toLong" || f == "toDouble" || f == "toByte") {
        int t = argument(ref p, mut ref c, e, 0, 0);
        if (!isNumber(t)) { wrongArgument(ref p, mut ref c, p.exprs[e].items[0].value, "a number", t); }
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

int checkCall(ref Tree p, mut ref Checker c, int e) {
    int loans = c.loans.length;
    c.calls += 1;
    int call = c.calls;
    int f = calledFunction(ref p, ref c, e);
    mut int result = 0;
    if (has(ref c.bad, e)) {        // already reported: look at the arguments only for mistakes inside them
        for (ref Item a : p.exprs[e].items) {
            if (isPlace(ref p, a.value)) {
                checkPlace(ref p, mut ref c, a.value, false);
            } else {
                checkValue(ref p, mut ref c, a.value, 0);
            }
        }
        if (f >= 0) { result = c.types.written[p.decls[f].result]; }
    } else if (f >= 0) {
        for (int n = 0; n < p.decls[f].params.length; n++) {
            int value = p.exprs[e].items[n].value;
            int want = c.types.written[p.decls[f].params[n].type];
            String mark = copy(ref p.decls[f].params[n].mark);
            if (mark == "ref" || mark == "mut ref") {
                lent(ref p, mut ref c, e, n, want, ref mark, call);
            } else if (p.exprs[e].items[n].mark == "" || !isPlace(ref p, value)) {
                checkValue(ref p, mut ref c, value, want);
            } else {
                checkPlace(ref p, mut ref c, value, false);
            }
        }
        result = c.types.written[p.decls[f].result];
        if (c.in_contract) {
            add(mut ref c.todos, Todo { call: e, to: f });
        } else {
            add(mut ref c.callees[c.current], f);
        }
    } else {
        String name = copy(ref p.exprs[e].text);
        if (name == "print" || name == "readInput" || name == "readBytes" || name == "writeBytes") {
            if (c.in_contract) {
                report(mut ref c.errors, p.exprs[e].at, "contract-changes",
                       "A contract cannot print or read input.", "", ref name);
            }
            c.acts[c.current] = true;
        }
        result = checkBuiltin(ref p, mut ref c, e, call);
    }
    endLoans(mut ref c, loans);
    return result;
}

int resultOf(ref Tree p, ref Checker c) { return c.types.written[p.decls[c.current].result]; }

int checkTry(ref Tree p, mut ref Checker c, int e) {
    long at = p.exprs[e].at;
    int t = checkValue(ref p, mut ref c, p.exprs[e].left, 0);
    if (c.in_contract) {
        report(mut ref c.errors, at, "bad-contract", "A contract cannot use `?`.",
               "Use `ensures case Ok(x) -> ...`.", "");
        return 0;
    }
    if (kindOf(ref c.types, resultOf(ref p, ref c)) != "Result") {
        reportRelated(mut ref c.errors, at, "bad-question", "`?` works only in a function that returns a `Result`.",
                      "Return a `Result`, or handle the failure with a `switch`.", "", p.decls[c.current].at);
    }
    if (t == 0) { return 0; }
    if (kindOf(ref c.types, t) != "Result") {
        mut String fix = "";
        if (kindOf(ref c.types, t) == "Option") { fix = "Write `orFail(option, \"message\")?`."; }
        reportTypes(mut ref c.errors, at, "bad-question", "`?` works only on a `Result`.", ref fix, "Result",
                    typeName(ref p, ref c.types, t));
        return 0;
    }
    return c.types.rows[t].a;
}

void movePart(mut ref Checker c, long at) {
    report(mut ref c.errors, at, "move-part", "A field or an item cannot be given away by naming it.",
           "Lend it with `ref`, or write `copy(ref ...)`.", "");
}

int checkStored(ref Tree p, mut ref Checker c, int e, boolean taken) {
    long at = p.exprs[e].at;
    int type = checkPlace(ref p, mut ref c, e, false);
    if (type == 0) { return 0; }
    boolean moves = taken && !isCopied(type);
    if (!isPlace(ref p, e)) {
        if (moves) { movePart(mut ref c, at); }
        return type;
    }
    if (!moves) {
        use(ref p, mut ref c, e, "read", 0);
    } else if (p.exprs[e].kind != "name") {
        use(ref p, mut ref c, e, "read", 0);
        movePart(mut ref c, at);
    } else {
        int v = findVar(ref c, ref p.exprs[e].text);
        if (c.vars[v].borrowed) {
            reportRelated(mut ref c.errors, at, "move-borrowed",
                          "This value was only lent, so it cannot be given away.",
                          "Lend it on with `ref`, or write `copy(ref ...)`.", ref p.exprs[e].text, c.vars[v].at);
        } else {
            use(ref p, mut ref c, e, "move", 0);
        }
    }
    return type;
}

int checkLiteral(ref Tree p, mut ref Checker c, int e) {
    if (p.exprs[e].op == "whole number") {
        String digits = withoutMarks(ref p.exprs[e].text);
        if (literalFits(ref digits, 1)) { return 1; }
        if (literalFits(ref digits, 2)) { return 2; }
        report(mut ref c.errors, p.exprs[e].at, "bad-number", "This number does not fit in a `long`.", "",
               ref p.exprs[e].text);
        return 0;
    }
    if (p.exprs[e].op == "number") { return 3; }
    if (p.exprs[e].op == "text") { return 7; }
    return 5;
}

int checkList(ref Tree p, mut ref Checker c, int e, int want) {
    long at = p.exprs[e].at;
    mut int item = 0;
    if (kindOf(ref c.types, want) == "List") { item = c.types.rows[want].a; }
    if (p.exprs[e].items.length == 0 && item == 0) {
        if (want > 0) {
            wrongType(ref p, mut ref c, at, want, "List");
        } else {
            report(mut ref c.errors, at, "needs-type", "The type of this empty list is not known here.",
                   "Put it in a variable first: `List<int> a = [];`.", "");
        }
    }
    for (ref Item i : p.exprs[e].items) {
        int t = checkValue(ref p, mut ref c, i.value, item);
        if (item == 0) { item = t; }
    }
    if (item == 0) { return 0; }
    return makeType(mut ref c.types, "List", -1, item, 0);
}

int checkUnary(ref Tree p, mut ref Checker c, int e) {
    int left = p.exprs[e].left;
    if (p.exprs[e].op == "!") {
        checkValue(ref p, mut ref c, left, 5);
        return 5;
    }
    switch (wholeLiteral(ref p, e)) {
        case Some(digits) -> {
            mut int type = 2;
            if (literalFits(ref digits, 1)) { type = 1; }
            return setType(mut ref c, left, type);
        }
        case None -> { }
    }
    int type = checkValue(ref p, mut ref c, left, 0);
    if (type == 4) {
        c.expr_to[left] = 1;
        return 1;
    }
    if (type > 0 && !isNumber(type)) {
        reportTypes(mut ref c.errors, p.exprs[e].at, "wrong-operands", "This operator does not work on this value.",
                    "", "a number", typeName(ref p, ref c.types, type));
        return 0;
    }
    return type;
}

// Finds the type of `e` and stores it. `taken` says whether the value is given away or only looked at.
int checkExpr(ref Tree p, mut ref Checker c, int e, int want, boolean taken) {
    mut int type = 0;
    switch (ref p.exprs[e].kind) {
        case "literal" -> { type = checkLiteral(ref p, mut ref c, e); }
        case "call" -> { type = checkCall(ref p, mut ref c, e); }
        case "struct" -> { type = checkStruct(ref p, mut ref c, e, want); }
        case "case" -> { type = checkCase(ref p, mut ref c, e, want); }
        case "try" -> { type = checkTry(ref p, mut ref c, e); }
        case "binary" -> { type = checkBinary(ref p, mut ref c, e); }
        case "unary" -> { type = checkUnary(ref p, mut ref c, e); }
        case "list" -> { type = checkList(ref p, mut ref c, e, want); }
        default -> { type = checkStored(ref p, mut ref c, e, taken); }
    }
    if (type == 6 && want != 6) {
        report(mut ref c.errors, p.exprs[e].at, "no-value",
               "This function returns nothing, so there is no value to use.", "", ref p.exprs[e].text);
        type = 0;
    }
    return setType(mut ref c, e, type);
}

// ---- Statements ----

void checkAssign(ref Tree p, mut ref Checker c, ref Stmt s) {
    int target = s.target;
    mut int type = checkPlace(ref p, mut ref c, target, true);
    if (p.exprs[target].kind == "index" && kindOf(ref c.types, c.expr_type[p.exprs[target].left]) == "Map") {
        report(mut ref c.errors, p.exprs[target].at, "map-index", "A value is not stored in a map like this.",
               "Write `put(mut ref map, key, value);`.", "");
        type = 0;
    }
    if (type == 0) {
        checkValue(ref p, mut ref c, s.value, 0);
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
    if (indexed || s.op != "=") { lend(ref p, mut ref c, target, "argument", 0); }
    if (s.op == "+=" && type == 7) {
        look(ref p, mut ref c, s.value, 7);
    } else if (s.op == "=") {
        checkValue(ref p, mut ref c, s.value, type);
    } else if (isNumber(type)) {
        checkValue(ref p, mut ref c, s.value, type);
    } else {
        checkValue(ref p, mut ref c, s.value, 0);
        reportTypes(mut ref c.errors, p.exprs[target].at, "wrong-operands",
                    "This operator does not work on this value.", "", "a number", typeName(ref p, ref c.types, type));
    }
    endLoans(mut ref c, loans);
    if (s.op == "=" && p.exprs[target].kind == "name") {        // a variable that was moved gets a new value
        int v = findVar(ref c, ref p.exprs[target].text);
        c.vars[v].moved = 0;
    }
    use(ref p, mut ref c, target, "change", 0);
}

void checkBindings(ref Tree p, mut ref Checker c, ref List<Name> names, long at, ref String text, int type,
                   int which, ref String mark) {
    int size = caseSize(ref p, ref c.types, type, which);
    for (int n = 0; n < names.length; n++) {
        mut int value = 0;
        if (n < size) { value = caseValue(ref p, ref c.types, type, which, n); }
        declare(mut ref c, ref names[n].text, names[n].at, value, mark == "mut ref", mark != "");
    }
    if (names.length != size) {
        report(mut ref c.errors, at, "wrong-value-count", "This case carries another number of values.",
               "Give each value a name.", ref text);
    }
}

void repeatedCase(mut ref Checker c, ref Arm a, long old) {
    reportRelated(mut ref c.errors, a.at, "repeated-case", "This case was already handled.", "Remove it.",
                  ref a.text, old);
}

void checkEnumArms(ref Tree p, mut ref Checker c, ref Stmt s, int type) {
    String name = typeName(ref p, ref c.types, type);
    mut boolean good = true;
    for (int i = 0; i < s.arms.length; i++) {
        if (s.arms[i].kind != "case") {
            good = false;
            reportTypes(mut ref c.errors, s.arms[i].at, "bad-pattern", "A `switch` on an enum lists its cases.", "",
                        ref name, ref s.arms[i].text);
            continue;
        }
        if (findCase(ref p, ref c.types, type, ref s.arms[i].text) < 0) {
            reportTypes(mut ref c.errors, s.arms[i].at, "unknown-case", "This enum has no case with this name.", "",
                        ref name, ref s.arms[i].text);
            suggestCase(ref p, mut ref c, s.arms[i].at, type, ref s.arms[i].text);
        }
        for (int j = 0; j < i; j++) {
            if (s.arms[j].text == s.arms[i].text) { repeatedCase(mut ref c, ref s.arms[i], s.arms[j].at); }
        }
    }
    if (!good) { return; }
    for (int i = 0; i < caseCount(ref p, ref c.types, type); i++) {
        String wanted = caseName(ref p, ref c.types, type, i);
        mut boolean listed = false;
        for (ref Arm a : s.arms) {
            if (a.text == wanted) { listed = true; }
        }
        if (!listed) {
            report(mut ref c.errors, s.at, "missing-case", "Every case of an enum must be listed.",
                   "Add this case.", ref wanted);
            return;
        }
    }
}

void checkLiteralArms(ref Tree p, mut ref Checker c, ref Stmt s, int type) {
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
            } else if (isDigit(ref first)) {
                good = literalFits(withoutMarks(ref value), type);
            }
        }
        if (!good) {
            reportTypes(mut ref c.errors, s.arms[i].at, "bad-pattern", "This `case` can never match the value.", "",
                        typeName(ref p, ref c.types, type), ref value);
        }
        for (int j = 0; j < i; j++) {
            if (s.arms[j].kind == "literal" && s.arms[j].negative == negative && s.arms[j].text == text) {
                repeatedCase(mut ref c, ref s.arms[i], s.arms[j].at);
            }
        }
    }
}

void checkSwitch(ref Tree p, mut ref Checker c, ref Stmt s) {
    int e = s.value;
    long at = p.exprs[e].at;
    mut int held = e;               // the place that is lent: for `map[key]`, the map
    mut boolean on_map = false;
    mut int type = 0;
    if (s.mark != "" && !isPlace(ref p, e)) {
        report(mut ref c.errors, at, "ref-not-needed", "This value has no name yet, so there is nothing to lend.",
               "Remove the mark.", "");
        type = checkValue(ref p, mut ref c, e, 0);
    } else if (s.mark != "") {
        type = checkPlace(ref p, mut ref c, e, true);
        on_map = p.exprs[e].kind == "index" && kindOf(ref c.types, c.expr_type[p.exprs[e].left]) == "Map";
        if (on_map) { held = p.exprs[e].left; }
        if (type > 0) {
            if (s.mark == "ref") {
                use(ref p, mut ref c, held, "lend", 0);
            } else {
                use(ref p, mut ref c, held, "lend to change", 0);
            }
        }
        if (isCopied(type)) {
            report(mut ref c.errors, at, "ref-not-needed", "Numbers and booleans are read without a mark.",
                   "Remove the mark.", "");
        }
    } else {
        type = checkValue(ref p, mut ref c, e, 0);
    }
    boolean cases = caseCount(ref p, ref c.types, type) > 0;
    if (cases) {
        checkEnumArms(ref p, mut ref c, ref s, type);
    } else if (type == 7 || type == 5 || (isNumber(type) && type != 3)) {
        checkLiteralArms(ref p, mut ref c, ref s, type);
    } else if (type > 0) {
        reportTypes(mut ref c.errors, at, "bad-switch", "A `switch` does not work on values of this type.",
                    "Use `if` and `else`.", "", typeName(ref p, ref c.types, type));
    }

    State before = save(ref c);
    mut State after = unreached(ref c);
    int loans = c.loans.length;
    int vars = c.vars.length;
    for (ref Arm a : s.arms) {
        restore(mut ref c, ref before);
        mut int which = -1;
        if (cases && a.kind == "case") { which = findCase(ref p, ref c.types, type, ref a.text); }
        // When a key is missing, nothing in the map is lent.
        if (s.mark != "" && !(on_map && which == 0)) {
            if (s.mark == "ref") {
                lend(ref p, mut ref c, held, "read", 0);
            } else {
                lend(ref p, mut ref c, held, "change", 0);
            }
        }
        if (which >= 0) {
            checkBindings(ref p, mut ref c, ref a.names, a.at, ref a.text, type, which, ref s.mark);
        } else {
            for (ref Name n : a.names) { declare(mut ref c, ref n.text, n.at, 0, true, true); }
        }
        checkBlock(ref p, mut ref c, ref a.body);
        endScope(mut ref c, vars);
        endLoans(mut ref c, loans);
        joinStates(mut ref after, save(ref c));
    }
    restore(mut ref c, ref after);
}

void startLoop(mut ref Checker c, int vars) {
    mut State nothing = unreached(ref c);
    while (nothing.moved.length > vars) { removeLast(mut ref nothing.moved); }
    add(mut ref c.loops, Loop { leave: copy(ref nothing), again: nothing });
}

// Joins the ways around a loop. `skipped` is the state when its condition is false.
void endLoop(mut ref Checker c, ref State entry, ref State skipped, boolean endless) {
    mut Loop loop = orStop(removeLast(mut ref c.loops), "every loop was started");
    joinStates(mut ref loop.again, save(ref c));
    if (loop.again.reached) {
        for (int i = 0; i < entry.moved.length && i < loop.again.moved.length; i++) {
            if (loop.again.moved[i] > 0 && entry.moved[i] == 0) {
                report(mut ref c.errors, loop.again.moved[i], "moved-in-loop",
                       "The next round of the loop would use this again, but it was given away.",
                       "Lend it with `ref`, or give away a `copy(ref ...)`.", ref c.vars[i].name);
            }
        }
    }
    restore(mut ref c, ref skipped);
    if (endless) { c.reached = false; }
    joinStates(mut ref loop.leave, save(ref c));
    restore(mut ref c, ref loop.leave);
}

void checkWhile(ref Tree p, mut ref Checker c, ref Stmt s) {
    startLoop(mut ref c, c.vars.length);
    State entry = save(ref c);
    checkValue(ref p, mut ref c, s.value, 5);
    State skipped = save(ref c);
    checkBlock(ref p, mut ref c, ref s.body);
    boolean endless = p.exprs[s.value].kind == "literal" && p.exprs[s.value].op == "true";
    endLoop(mut ref c, ref entry, ref skipped, endless);
}

void checkCount(ref Tree p, mut ref Checker c, ref Stmt s) {
    int vars = c.vars.length;
    int type = resolve(ref p, mut ref c, s.type);
    checkValue(ref p, mut ref c, s.value, type);
    declare(mut ref c, ref s.name, p.types[s.type].at, type, false, false);
    useLastVar(mut ref c);
    startLoop(mut ref c, c.vars.length);
    State entry = save(ref c);
    checkValue(ref p, mut ref c, s.condition, 5);
    State skipped = save(ref c);
    checkBlock(ref p, mut ref c, ref s.body);
    int loop = c.loops.length - 1;
    State now = save(ref c);
    joinStates(mut ref c.loops[loop].again, ref now);       // the step comes after every `continue` too
    State again = copy(ref c.loops[loop].again);
    restore(mut ref c, ref again);
    if (s.step >= 0) { checkValue(ref p, mut ref c, s.step, type); }
    endLoop(mut ref c, ref entry, ref skipped, false);
    endScope(mut ref c, vars);
}

void checkEach(ref Tree p, mut ref Checker c, ref Stmt s) {
    int e = s.value;
    long at = p.exprs[e].at;
    int vars = c.vars.length;
    int loans = c.loans.length;
    int item = resolve(ref p, mut ref c, s.type);
    mut int list = 0;
    if (isPlace(ref p, e) && (s.mark != "" || isCopied(item))) {
        list = checkPlace(ref p, mut ref c, e, false);
        if (s.mark == "mut ref") {
            if (list > 0) { use(ref p, mut ref c, e, "lend to change", 0); }
            lend(ref p, mut ref c, e, "change", 0);
        } else {
            if (list > 0) { use(ref p, mut ref c, e, "lend", 0); }
            lend(ref p, mut ref c, e, "read", 0);
        }
    } else if (s.mark == "ref" || isCopied(item)) {
        list = look(ref p, mut ref c, e, 0);
    } else {
        if (s.mark == "mut ref") {
            report(mut ref c.errors, at, "needs-variable", "This loop changes the items, so it needs a variable.",
                   "Put the list in a `mut` variable first.", "");
        }
        mut int want = 0;
        if (item > 0) { want = makeType(mut ref c.types, "List", -1, item, 0); }
        list = checkValue(ref p, mut ref c, e, want);
    }
    if (list > 0 && kindOf(ref c.types, list) != "List") {
        mut String fix = "";
        if (kindOf(ref c.types, list) == "Map") { fix = "Go through `keys(ref map)`."; }
        reportTypes(mut ref c.errors, at, "not-a-list", "This kind of loop goes through a list.", ref fix, "",
                    typeName(ref p, ref c.types, list));
    } else if (list > 0 && item > 0 && c.types.rows[list].a != item) {
        reportTypes(mut ref c.errors, p.types[s.type].at, "type-mismatch", "The items of the list have another type.",
                    "", typeName(ref p, ref c.types, c.types.rows[list].a), typeName(ref p, ref c.types, item));
    }
    // Each round has its own item, which may be given away.
    State entry = save(ref c);
    declare(mut ref c, ref s.name, p.types[s.type].at, item, s.mark == "mut ref", s.mark != "");
    useLastVar(mut ref c);
    startLoop(mut ref c, vars);
    checkBlock(ref p, mut ref c, ref s.body);
    endLoop(mut ref c, ref entry, ref entry, false);
    endScope(mut ref c, vars);
    endLoans(mut ref c, loans);
}

void checkReturn(ref Tree p, mut ref Checker c, ref Stmt s) {
    int want = resultOf(ref p, ref c);
    if (s.value >= 0 && want == 6) {
        reportRelated(mut ref c.errors, p.exprs[s.value].at, "return-value", "This function returns nothing.",
                      "Write `return;`, or change the type that the function returns.", "", p.decls[c.current].at);
        checkValue(ref p, mut ref c, s.value, 0);
    } else if (s.value >= 0) {
        checkValue(ref p, mut ref c, s.value, want);
    } else if (want != 6) {
        mut String fix = "";
        if (kindOf(ref c.types, want) == "Result" && c.types.rows[want].a == 6) { fix = "Write `return Ok();`."; }
        reportTypes(mut ref c.errors, s.at, "return-value", "This function must return a value.", ref fix,
                    typeName(ref p, ref c.types, want), "");
    }
    c.reached = false;
}

void checkExprStatement(ref Tree p, mut ref Checker c, int e) {
    if (p.exprs[e].kind != "call" && p.exprs[e].kind != "try") {
        look(ref p, mut ref c, e, 0);
        report(mut ref c.errors, p.exprs[e].at, "unused-value",
               "This value is worked out, but nothing is done with it.", "Store it in a variable, or remove it.", "");
        return;
    }
    int type = checkExpr(ref p, mut ref c, e, 6, true);
    if (kindOf(ref c.types, type) == "Result") {
        report(mut ref c.errors, p.exprs[e].at, "unused-result",
               "This `Result` is ignored, so a failure would be lost.",
               "Add `?`, or handle it with a `switch`.", "");
    }
    if (p.exprs[e].kind == "call" && p.exprs[e].text == "stop" && !has(ref c.functions, "stop")) {
        c.reached = false;
    }
}

void checkIf(ref Tree p, mut ref Checker c, ref Stmt s) {
    mut State after = unreached(ref c);
    mut boolean has_else = false;
    for (ref Arm a : s.arms) {
        if (a.kind == "else") {
            has_else = true;
            checkBlock(ref p, mut ref c, ref a.body);
            joinStates(mut ref after, save(ref c));
        } else {
            checkValue(ref p, mut ref c, a.condition, 5);
            State skipped = save(ref c);
            checkBlock(ref p, mut ref c, ref a.body);
            joinStates(mut ref after, save(ref c));
            restore(mut ref c, ref skipped);
        }
    }
    if (!has_else) { joinStates(mut ref after, save(ref c)); }
    restore(mut ref c, ref after);
}

void checkStatement(ref Tree p, mut ref Checker c, ref Stmt s) {
    switch (ref s.kind) {
        case "declare" -> {
            int type = resolve(ref p, mut ref c, s.type);
            checkValue(ref p, mut ref c, s.value, type);
            declare(mut ref c, ref s.name, p.types[s.type].at, type, s.mark == "mut", false);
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
            State now = save(ref c);
            int loop = c.loops.length - 1;
            if (s.kind == "break") {
                joinStates(mut ref c.loops[loop].leave, ref now);
            } else {
                joinStates(mut ref c.loops[loop].again, ref now);
            }
            c.reached = false;
        }
    }
}

void checkBlock(ref Tree p, mut ref Checker c, ref List<Stmt> block) {
    int vars = c.vars.length;
    for (ref Stmt s : block) { checkStatement(ref p, mut ref c, ref s); }
    endScope(mut ref c, vars);
}

// ---- Declarations ----

void checkContract(ref Tree p, mut ref Checker c, ref Contract k) {
    int vars = c.vars.length;
    int result = resultOf(ref p, ref c);
    c.in_contract = true;
    if (k.ensures_ && result != 6) { declare(mut ref c, "result", k.at, result, false, true); }
    if (k.only_case != "") {
        int which = findCase(ref p, ref c.types, result, ref k.only_case);
        if (which >= 0) {
            checkBindings(ref p, mut ref c, ref k.names, k.at, ref k.only_case, result, which, "ref");
        } else {
            reportTypes(mut ref c.errors, k.at, "unknown-case",
                        "The function does not return a value with this case.", "",
                        typeName(ref p, ref c.types, result), ref k.only_case);
            suggestCase(ref p, mut ref c, k.at, result, ref k.only_case);
            for (ref Name n : k.names) { declare(mut ref c, ref n.text, n.at, 0, false, true); }
        }
    }
    checkValue(ref p, mut ref c, k.value, 5);
    endScope(mut ref c, vars);
    c.in_contract = false;
}

void checkFunction(ref Tree p, mut ref Checker c, int f) {
    c.current = f;
    c.vars = [];
    c.loans = [];
    c.loops = [];
    c.reached = true;
    for (ref Param param : p.decls[f].params) {
        declare(mut ref c, ref param.name, param.at, c.types.written[param.type],
                param.mark == "mut" || param.mark == "mut ref", param.mark == "ref" || param.mark == "mut ref");
        useLastVar(mut ref c);
    }
    for (ref Contract k : p.decls[f].contracts) {
        if (!k.ensures_) { checkContract(ref p, mut ref c, ref k); }
    }
    checkBlock(ref p, mut ref c, ref p.decls[f].body);
    int result = resultOf(ref p, ref c);
    if (c.reached && result > 0 && result != 6) {
        mut String fix = "Return a value on every path.";
        if (c.types.rows[result].a == 6) { fix = "End it with `return Ok();`."; }
        reportTypes(mut ref c.errors, p.decls[f].at, "missing-return",
                    "This function can end without returning a value.", ref fix, typeName(ref p, ref c.types, result), "");
    }
    // A promise cannot mention what the function may have given away by then.
    for (mut ref Var v : c.vars) { v.moved = v.ever_moved; }
    for (ref Contract k : p.decls[f].contracts) {
        if (k.ensures_) { checkContract(ref p, mut ref c, ref k); }
    }
}

void checkRepeated(mut ref Errors errors, ref List<Param> list, ref String message) {
    for (int i = 0; i < list.length; i++) {
        for (int j = 0; j < i; j++) {
            if (list[i].name == list[j].name) {
                reportRelated(mut ref errors, list[i].at, "repeated-name", ref message, "", ref list[i].name, list[j].at);
            }
        }
    }
}

// Is there a `wanted` inside `from`, with nothing but structs in between?
boolean containsStruct(ref Tree p, ref Types t, int from, int wanted, mut ref Map<int, boolean> seen) {
    if (has(ref seen, from)) { return false; }
    put(mut ref seen, from, true);
    for (ref Param f : p.decls[from].params) {
        int type = t.written[f.type];
        if (t.rows[type].kind == "struct") {
            int inner = t.rows[type].decl;
            if (inner == wanted || containsStruct(ref p, ref t, inner, wanted, mut ref seen)) { return true; }
        }
    }
    return false;
}

void checkDeclarations(ref Tree p, mut ref Checker c) {
    mut Map<String, long> functions = Map {};
    mut Map<String, long> types = Map {};
    for (ref Decl d : p.decls) {
        mut long old = 0;
        if (d.kind == "function") {
            old = orElse(get(ref functions, ref d.name), 0);
            if (old == 0) { put(mut ref functions, copy(ref d.name), d.at); }
        } else {
            old = orElse(get(ref types, ref d.name), 0);
            if (old == 0) { put(mut ref types, copy(ref d.name), d.at); }
        }
        if (old > 0) {
            reportRelated(mut ref c.errors, d.at, "repeated-name", "This name is already declared.",
                          "Choose another name.", ref d.name, old);
        }
        for (ref Param param : d.params) { resolve(ref p, mut ref c, param.type); }
        resolve(ref p, mut ref c, d.result);
        if (d.kind == "struct") {
            checkRepeated(mut ref c.errors, ref d.params, "This struct already has a field with this name.");
        }
        for (int i = 0; i < d.cases.length; i++) {
            for (ref Param v : d.cases[i].values) { resolve(ref p, mut ref c, v.type); }
            checkRepeated(mut ref c.errors, ref d.cases[i].values, "This case already has a value with this name.");
            for (int j = 0; j < i; j++) {
                if (d.cases[i].name == d.cases[j].name) {
                    reportRelated(mut ref c.errors, d.cases[i].at, "repeated-name",
                                  "This enum already has a case with this name.", "", ref d.cases[i].name,
                                  d.cases[j].at);
                }
            }
        }
    }
    for (int i = 0; i < p.decls.length; i++) {
        mut Map<int, boolean> seen = Map {};
        if (p.decls[i].kind == "struct" && containsStruct(ref p, ref c.types, i, i, mut ref seen)) {
            report(mut ref c.errors, p.decls[i].at, "infinite-struct",
                   "This struct contains itself, so it would never end.",
                   "Put the inner one in an `Option` or a `List`.", ref p.decls[i].name);
        }
    }
}

boolean callsOneThatActs(ref Checker c, int f) {
    for (int to : c.callees[f]) {
        if (c.acts[to]) { return true; }
    }
    return false;
}

void check(ref Tree p, mut ref Checker c, boolean needs_main) {
    checkDeclarations(ref p, mut ref c);
    for (int i = 0; i < p.decls.length; i++) {
        if (p.decls[i].kind == "function") { checkFunction(ref p, mut ref c, i); }
    }
    if (needs_main && !has(ref c.functions, "main")) {
        report(mut ref c.errors, place(1, 1), "no-main", "A program starts at `main`, but there is none.",
               "Add `void main() { ... }`.", "");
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
    for (int i = c.todos.length - 1; i >= 0; i--) {
        int e = c.todos[i].call;
        if (c.acts[c.todos[i].to]) {
            reportRelated(mut ref c.errors, p.exprs[e].at, "contract-changes",
                          "A contract cannot print or read input.", "", ref p.exprs[e].text,
                          p.decls[c.todos[i].to].at);
        }
    }
}

// ---- Generator: writes a checked program as C ----
// Every step of an expression goes into a variable of its own, so that C evaluates them in the order
// that the checker assumed.
//
// Values that own memory are listed in `owned` from the moment they exist until something takes them.
// Whatever is still listed at the end of a statement or a block is freed there.

struct GenVar {
    String name;
    String c;                   // its name in C
    int type;
    boolean pointer;
}

struct Owned {
    String c;                   // empty once it was taken
    int type;
}

struct Gen {
    Checker c;
    List<GenVar> vars;
    List<Owned> owned;
    int next;                   // numbers the names in C
    int body;                   // `owned` items before this one belong to the parameters
    int loop;                   // `owned` items from here on belong to the body of the nearest loop
    int loop_label;             // 0 if C's own `continue` does what is needed
    int current;                // the function being written
    String out;
}

void emit(mut ref Gen g, ref String line) {
    g.out += line;
    g.out += "\n";
}

String fresh(mut ref Gen g) {
    g.next += 1;
    return "t" + toString(g.next);
}

String varName(mut ref Gen g, ref String name) {
    g.next += 1;
    return "v_" + name + "_" + toString(g.next);
}

boolean genHolds(ref Tree p, mut ref Gen g, int type) { return holdsMemory(ref p, mut ref g.c.types, type); }
boolean genBoxed(ref Tree p, mut ref Gen g, int type) { return isBoxed(ref p, mut ref g.c.types, type); }
int typeOf(ref Gen g, int e) { return g.c.expr_type[e]; }
String lineText(ref Tree p, int e) { return toString(lineOf(p.exprs[e].at)); }
int inner(ref Gen g, int type) { return g.c.types.rows[type].a; }

// ---- Types in C ----

String cType(ref Gen g, int id) {
    switch (id) {
        case 0 -> { return "void"; }
        case 1 -> { return "int32_t"; }
        case 2 -> { return "int64_t"; }
        case 3 -> { return "double"; }
        case 4 -> { return "uint8_t"; }
        case 5 -> { return "bool"; }
        case 6 -> { return "void"; }
        case 7 -> { return "mote_string"; }
        default -> { }
    }
    if (g.c.types.rows[id].kind == "List") { return "mote_list"; }
    if (g.c.types.rows[id].kind == "Map") { return "mote_map"; }
    return "T" + toString(id);
}

boolean isTextKey(ref Gen g, int map) { return g.c.types.rows[map].a == 7; }

String textKey(ref Gen g, int map) {
    if (isTextKey(ref g, map)) { return "1"; }
    return "0";
}

// One value inside an enum. `base` is the enum itself.
String payload(ref Tree p, mut ref Gen g, int type, int which, int n, ref String base) {
    String start = base + ".u.c" + toString(which);
    if (genBoxed(ref p, mut ref g, type)) { return start + "->f" + toString(n); }
    return start + ".f" + toString(n);
}

String blockName(int id, int which) { return "B" + toString(id) + "_" + toString(which); }

void definePayload(ref Tree p, mut ref Gen g, int id, int which) {
    int n = caseSize(ref p, ref g.c.types, id, which);
    if (n == 0) { return; }
    mut String line = "struct " + blockName(id, which) + " {";
    for (int i = 0; i < n; i++) {
        line += " " + cType(ref g, caseValue(ref p, ref g.c.types, id, which, i)) + " f" + toString(i) + ";";
    }
    emit(mut ref g, line + " };");
}

// C wants a type to be complete before it is used inside another.
void defineType(ref Tree p, mut ref Gen g, int id, mut ref List<boolean> done) {
    String kind = kindOf(ref g.c.types, id);
    int cases = caseCount(ref p, ref g.c.types, id);
    if (done[id] || (cases == 0 && kind != "struct")) { return; }
    done[id] = true;
    mut String line = "struct T" + toString(id) + " {";
    if (kind == "struct") {
        int d = g.c.types.rows[id].decl;
        for (ref Param f : p.decls[d].params) {
            defineType(ref p, mut ref g, g.c.types.written[f.type], mut ref done);
            line += " " + cType(ref g, g.c.types.written[f.type]) + " m_" + f.name + ";";
        }
        if (p.decls[d].params.length == 0) { line += " char nothing;"; }
        emit(mut ref g, line + " };");
        return;
    }
    line += " int32_t tag;";
    boolean boxed = genBoxed(ref p, mut ref g, id);
    mut boolean any = false;
    for (int i = 0; i < cases; i++) {
        int size = caseSize(ref p, ref g.c.types, id, i);
        if (size == 0) { continue; }
        if (!boxed) {
            for (int k = 0; k < size; k++) {
                int value = caseValue(ref p, ref g.c.types, id, i, k);
                defineType(ref p, mut ref g, value, mut ref done);
            }
            definePayload(ref p, mut ref g, id, i);
        }
        if (!any) { line += " union {"; }
        line += " " + blockName(id, i) + " ";
        if (boxed) { line += "*"; }
        line += "c" + toString(i) + ";";
        any = true;
    }
    if (any) { line += " } u;"; }
    emit(mut ref g, line + " };");
}

String copyField(ref Tree p, mut ref Gen g, int type, ref String to, ref String from) {
    if (genHolds(ref p, mut ref g, type)) {
        return " copy" + toString(type) + "(&" + to + ", &" + from + ");";
    }
    return " " + to + " = " + from + ";";
}

// The functions that make each case, and that take the value out of an `Option` or a `Result`.
void caseFunctions(ref Tree p, mut ref Gen g, int id) {
    String name = "T" + toString(id);
    boolean boxed = genBoxed(ref p, mut ref g, id);
    int cases = caseCount(ref p, ref g.c.types, id);
    for (int i = 0; i < cases; i++) {
        int n = caseSize(ref p, ref g.c.types, id, i);
        mut String line = "static inline " + name + " make" + toString(id) + "_" + toString(i) + "(";
        for (int k = 0; k < n; k++) {
            if (k > 0) { line += ", "; }
            line += cType(ref g, caseValue(ref p, ref g.c.types, id, i, k)) + " a" + toString(k);
        }
        if (n == 0) { line += "void"; }
        line += ") { " + name + " r; memset(&r, 0, sizeof r); r.tag = " + toString(i) + ";";
        if (boxed && n > 0) { line += " r.u.c" + toString(i) + " = mote_alloc(sizeof(" + blockName(id, i) + "));"; }
        for (int k = 0; k < n; k++) {
            line += " " + payload(ref p, mut ref g, id, i, k, "r") + " = a" + toString(k) + ";";
        }
        emit(mut ref g, line + " return r; }");
    }
    if (g.c.types.rows[id].kind == "enum") { return; }
    for (int i = 0; i < cases; i++) {
        if (caseSize(ref p, ref g.c.types, id, i) == 0) { continue; }
        String value = cType(ref g, caseValue(ref p, ref g.c.types, id, i, 0));
        mut String line = "static inline " + value + " take" + toString(id) + "_" + toString(i) + "(" + name + " *x) { ";
        line += value + " v = " + payload(ref p, mut ref g, id, i, 0, "(*x)") + ";";
        if (boxed) { line += " mote_free(x->u.c" + toString(i) + ", sizeof(" + blockName(id, i) + "));"; }
        emit(mut ref g, line + " memset(x, 0, sizeof *x); return v; }");
    }
}

// The functions that free the block of each case, for an enum that contains itself.
void blockFunctions(ref Tree p, mut ref Gen g, int id) {
    for (int i = 0; i < caseCount(ref p, ref g.c.types, id); i++) {
        int n = caseSize(ref p, ref g.c.types, id, i);
        if (n == 0) { continue; }
        String block = blockName(id, i);
        mut String line = "static void drop" + block + "(void *p) { " + block + " *x = p;";
        mut boolean memory = false;
        for (int k = 0; k < n; k++) {
            int value = caseValue(ref p, ref g.c.types, id, i, k);
            if (genHolds(ref p, mut ref g, value)) {
                line += " drop" + toString(value) + "(&x->f" + toString(k) + ");";
                memory = true;
            }
        }
        emit(mut ref g, line + " (void)x; }");
        mut String drop = "NULL";
        if (memory) { drop = "drop" + block; }
        emit(mut ref g, "static const mote_type D" + block + " = {sizeof(" + block + "), NULL, " + drop + "};");
    }
}

void dropFunction(ref Tree p, mut ref Gen g, int id) {
    String kind = kindOf(ref g.c.types, id);
    boolean boxed = genBoxed(ref p, mut ref g, id);
    mut String line = "static void drop" + toString(id) + "(void *p) { " + cType(ref g, id) + " *x = p;";
    if (kind == "String") { line += " mote_string_drop(x);"; }
    if (kind == "List") { line += " mote_list_drop(x, &D" + toString(g.c.types.rows[id].a) + ");"; }
    if (kind == "Map") {
        line += " mote_map_drop(x, " + textKey(ref g, id) + ", &D" + toString(g.c.types.rows[id].b) + ");";
    }
    if (kind == "struct") {
        for (ref Param f : p.decls[g.c.types.rows[id].decl].params) {
            int type = g.c.types.written[f.type];
            if (genHolds(ref p, mut ref g, type)) { line += " drop" + toString(type) + "(&x->m_" + f.name + ");"; }
        }
    }
    for (int i = 0; i < caseCount(ref p, ref g.c.types, id); i++) {
        int n = caseSize(ref p, ref g.c.types, id, i);
        if (n == 0) { continue; }
        String block = blockName(id, i);
        line += " if (x->tag == " + toString(i) + ") {";
        if (boxed) {
            line += " mote_drop_block(x->u.c" + toString(i) + ", 1, sizeof(" + block + "), &D" + block + ");";
        } else {
            for (int k = 0; k < n; k++) {
                int value = caseValue(ref p, ref g.c.types, id, i, k);
                if (genHolds(ref p, mut ref g, value)) {
                    line += " drop" + toString(value) + "(&x->u.c" + toString(i) + ".f" + toString(k) + ");";
                }
            }
        }
        line += " }";
    }
    emit(mut ref g, line + " }");
}

void copyFunction(ref Tree p, mut ref Gen g, int id) {
    String kind = kindOf(ref g.c.types, id);
    String c = cType(ref g, id);
    boolean boxed = genBoxed(ref p, mut ref g, id);
    int cases = caseCount(ref p, ref g.c.types, id);
    mut String line = "static void copy" + toString(id) + "(void *to, const void *from) { " + c + " *r = to; const "
        + c + " *x = from;";
    if (kind == "String") { line += " *r = mote_string_copy(x);"; }
    if (kind == "List") { line += " *r = mote_list_copy(x, &D" + toString(g.c.types.rows[id].a) + ");"; }
    if (kind == "Map") {
        line += " *r = mote_map_copy(x, " + textKey(ref g, id) + ", &D" + toString(g.c.types.rows[id].b) + ");";
    }
    if (kind == "struct") {
        for (ref Param f : p.decls[g.c.types.rows[id].decl].params) {
            line += copyField(ref p, mut ref g, g.c.types.written[f.type], "r->m_" + f.name, "x->m_" + f.name);
        }
    }
    if (cases > 0) {
        if (boxed) { line += " mote_enter(0);"; }
        line += " memset(r, 0, sizeof *r); r->tag = x->tag;";
    }
    for (int i = 0; i < cases; i++) {
        int n = caseSize(ref p, ref g.c.types, id, i);
        if (n == 0) { continue; }
        line += " if (x->tag == " + toString(i) + ") {";
        if (boxed) { line += " r->u.c" + toString(i) + " = mote_alloc(sizeof(" + blockName(id, i) + "));"; }
        for (int k = 0; k < n; k++) {
            int value = caseValue(ref p, ref g.c.types, id, i, k);
            String to = payload(ref p, mut ref g, id, i, k, "(*r)");
            String from = payload(ref p, mut ref g, id, i, k, "(*x)");
            line += copyField(ref p, mut ref g, value, ref to, ref from);
        }
        line += " }";
    }
    emit(mut ref g, line + " }");
}

void genTypes(ref Tree p, mut ref Gen g) {
    int n = g.c.types.rows.length;
    mut List<boolean> done = [];
    for (int id = 0; id < n; id++) {
        add(mut ref done, false);
        int cases = caseCount(ref p, ref g.c.types, id);
        if (cases == 0 && g.c.types.rows[id].kind != "struct" && g.c.types.rows[id].kind != "enum") { continue; }
        String name = "T" + toString(id);
        String shown = typeName(ref p, ref g.c.types, id);
        emit(mut ref g, "typedef struct " + name + " " + name + "; // " + shown);
        for (int i = 0; i < cases; i++) {
            if (caseSize(ref p, ref g.c.types, id, i) > 0) {
                emit(mut ref g, "typedef struct " + blockName(id, i) + " " + blockName(id, i) + ";");
            }
        }
    }
    for (int id = 1; id < n; id++) { defineType(ref p, mut ref g, id, mut ref done); }
    for (int id = 1; id < n; id++) {
        if (genBoxed(ref p, mut ref g, id)) {
            for (int i = 0; i < caseCount(ref p, ref g.c.types, id); i++) { definePayload(ref p, mut ref g, id, i); }
        }
    }
    for (int id = 1; id < n; id++) {
        if (id == 6) { continue; }
        String number = toString(id);
        mut String line = "static const mote_type D" + number + ";";
        if (genHolds(ref p, mut ref g, id)) {
            line += " static void drop" + number + "(void *p); static void copy" + number
                + "(void *to, const void *from);";
        }
        emit(mut ref g, ref line);
    }
    for (int id = 1; id < n; id++) {
        if (id == 6) { continue; }
        String number = toString(id);
        String start = "static const mote_type D" + number + " = {sizeof(" + cType(ref g, id) + "), ";
        caseFunctions(ref p, mut ref g, id);
        if (genHolds(ref p, mut ref g, id)) {
            if (genBoxed(ref p, mut ref g, id)) { blockFunctions(ref p, mut ref g, id); }
            dropFunction(ref p, mut ref g, id);
            copyFunction(ref p, mut ref g, id);
            emit(mut ref g, start + "copy" + number + ", drop" + number + "};");
        } else {
            emit(mut ref g, start + "NULL, NULL};");
        }
    }
}

// ---- Names and owned values ----

int genVar(ref Gen g, ref String name) {
    for (int i = g.vars.length - 1; i >= 0; i--) {
        if (g.vars[i].name == name) { return i; }
    }
    stop("the checker found every variable");
}

void addVar(mut ref Gen g, ref String name, ref String c, int type, boolean pointer) {
    add(mut ref g.vars, GenVar { name: copy(ref name), c: copy(ref c), type: type, pointer: pointer });
}

void endVars(mut ref Gen g, int n) {
    while (g.vars.length > n) { removeLast(mut ref g.vars); }
}

void own(ref Tree p, mut ref Gen g, ref String c, int type) {
    if (genHolds(ref p, mut ref g, type)) { add(mut ref g.owned, Owned { c: copy(ref c), type: type }); }
}

// Something else owns this value from now on.
void taken(mut ref Gen g, ref String c) {
    for (int i = g.owned.length - 1; i >= 0; i--) {
        if (g.owned[i].c == c) {
            g.owned[i].c = "";
            return;
        }
    }
}

void allTaken(mut ref Gen g, ref List<String> values) {
    for (ref String c : values) { taken(mut ref g, ref c); }
}

void dropFrom(mut ref Gen g, int first) {
    for (int i = g.owned.length - 1; i >= first; i--) {
        if (g.owned[i].c != "") {
            String line = "drop" + toString(g.owned[i].type) + "(&" + g.owned[i].c + ");";
            emit(mut ref g, ref line);
        }
    }
}

void release(mut ref Gen g, int first) {
    dropFrom(mut ref g, first);
    while (g.owned.length > first) { removeLast(mut ref g.owned); }
}

String temp(ref Tree p, mut ref Gen g, int type, ref String value) {
    String name = fresh(mut ref g);
    emit(mut ref g, cType(ref g, type) + " " + name + " = " + value + ";");
    own(ref p, mut ref g, ref name, type);
    return name;
}

// ---- Expressions ----

String textLiteral(ref String source) {
    mut String s = "MOTE_LIT(\"";
    List<String> all = chars(ref source);
    mut int size = 0;
    mut boolean escaped = false;
    for (int i = 1; i < all.length - 1; i++) {
        String c = copy(ref all[i]);
        if (escaped) {
            s += "\\" + c;
            size += 1;
            escaped = false;
        } else if (c == "\\") {
            escaped = true;
        } else {
            for (byte b : toBytes(ref c)) {
                size += 1;
                if (b < 32 || b >= 127 || c == "?") {
                    s += "\\" + toString(b / 64) + toString(b / 8 % 8) + toString(b % 8);
                } else {
                    s += c;
                }
            }
        }
    }
    return s + "\", " + toString(size) + ")";
}

String numberLiteral(ref String digits, int type) {
    if (type == 3) { return "(" + digits + ".0)"; }
    if (type == 2) {
        if (digits == "-9223372036854775808") { return "INT64_MIN"; }
        return "INT64_C(" + digits + ")";
    }
    if (digits == "-2147483648") { return "INT32_MIN"; }
    return "(" + digits + ")";
}

// Something that has an address in C: a variable, a field or an item.
String genPlace(ref Tree p, mut ref Gen g, int e) {
    if (p.exprs[e].kind == "name") {
        int v = genVar(ref g, ref p.exprs[e].text);
        if (g.vars[v].pointer) { return "(*" + g.vars[v].c + ")"; }
        return copy(ref g.vars[v].c);
    }
    if (!isStored(ref p, e)) { return genValue(ref p, mut ref g, e); }
    int left = p.exprs[e].left;
    String base = genPlace(ref p, mut ref g, left);
    if (p.exprs[e].kind == "field") {
        if (kindOf(ref g.c.types, typeOf(ref g, left)) != "struct") { return base + ".len"; }
        return base + ".m_" + p.exprs[e].text;
    }
    String index = genValue(ref p, mut ref g, p.exprs[e].right);
    String checked = temp(ref p, mut ref g, 1,
                          "mote_index(" + index + ", " + base + ".len, " + lineText(ref p, e) + ")");
    return "((" + cType(ref g, typeOf(ref g, e)) + " *)" + base + ".p)[" + checked + "]";
}

// The address of a value that is only looked at.
String genRef(ref Tree p, mut ref Gen g, int e) {
    if (isStored(ref p, e) && g.c.expr_to[e] == 0) { return "&" + genPlace(ref p, mut ref g, e); }
    String value = genValue(ref p, mut ref g, e);
    if (isCopied(typeOf(ref g, e))) {
        int type = valueType(ref g.c, e);
        return "&" + temp(ref p, mut ref g, type, ref value);
    }
    return "&" + value;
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

String numberName(int type) {
    switch (type) {
        case 1 -> { return "int"; }
        case 2 -> { return "long"; }
        case 4 -> { return "byte"; }
        default -> { return "double"; }
    }
}

// The start of the names of functions that print a number or a boolean, or make text of it.
String plainName(int type) {
    if (type == 5) { return "bool"; }
    if (type == 3) { return "double"; }
    return "long";
}

String genLogic(ref Tree p, mut ref Gen g, int e) {
    String first = genValue(ref p, mut ref g, p.exprs[e].left);
    String t = temp(ref p, mut ref g, 5, ref first);
    if (p.exprs[e].op == "||") { emit(mut ref g, "if (!" + t + ") {"); } else { emit(mut ref g, "if (" + t + ") {"); }
    int owned = g.owned.length;
    String second = genValue(ref p, mut ref g, p.exprs[e].right);
    emit(mut ref g, t + " = " + second + ";");
    release(mut ref g, owned);
    emit(mut ref g, "}");
    return t;
}

String genBinary(ref Tree p, mut ref Gen g, int e) {
    int l = p.exprs[e].left;
    int r = p.exprs[e].right;
    String op = copy(ref p.exprs[e].op);
    if (op == "&&" || op == "||") { return genLogic(ref p, mut ref g, e); }
    int type = typeOf(ref g, l);
    if (type == 7) {
        if (op == "+" && !isStored(ref p, l) && p.exprs[l].kind != "literal") {
            String left = genValue(ref p, mut ref g, l);        // nobody else has this text, so add to it
            String right = genRef(ref p, mut ref g, r);
            emit(mut ref g, "mote_append(&" + left + ", " + right + ");");
            return left;
        }
        String left = genRef(ref p, mut ref g, l);
        String both = left + ", " + genRef(ref p, mut ref g, r);
        if (op == "+") { return temp(ref p, mut ref g, 7, "mote_concat(" + both + ")"); }
        if (op == "==") { return temp(ref p, mut ref g, 5, "mote_equal(" + both + ")"); }
        if (op == "!=") { return temp(ref p, mut ref g, 5, "!mote_equal(" + both + ")"); }
        return temp(ref p, mut ref g, 5, "mote_compare(" + both + ") " + op + " 0");
    }
    if (kindOf(ref g.c.types, type) == "enum") {
        String left = genRef(ref p, mut ref g, l);
        String right = genRef(ref p, mut ref g, r);
        return temp(ref p, mut ref g, 5, "(" + left + ")->tag " + op + " (" + right + ")->tag");
    }
    String left = genValue(ref p, mut ref g, l);
    String right = genValue(ref p, mut ref g, r);
    int result = typeOf(ref g, e);
    if (result == 5) { return temp(ref p, mut ref g, 5, left + " " + op + " " + right); }
    return temp(ref p, mut ref g, result, "mote_" + operatorName(ref op) + "_" + numberName(result) + "(" + left
                + ", " + right + ", " + lineText(ref p, e) + ")");
}

// The key of a map. If it is given away, the caller must call `taken` with `genValue` itself.
String genKey(ref Tree p, mut ref Gen g, int e, int map) {
    if (!isTextKey(ref g, map)) { return "(mote_key){.n = " + genValue(ref p, mut ref g, e) + "}"; }
    return "(mote_key){.s = *(" + genRef(ref p, mut ref g, e) + ")}";
}

String genCopy(ref Tree p, mut ref Gen g, int type, ref String from) {
    if (!genHolds(ref p, mut ref g, type)) { return temp(ref p, mut ref g, type, ref from); }
    String name = fresh(mut ref g);
    emit(mut ref g, cType(ref g, type) + " " + name + "; copy" + toString(type) + "(&" + name + ", &" + from + ");");
    own(ref p, mut ref g, ref name, type);
    return name;
}

String genListCall(ref Tree p, mut ref Gen g, int e, ref String f, ref List<int> args) {
    int type = typeOf(ref g, e);
    String line = lineText(ref p, e);
    String item = cType(ref g, inner(ref g, typeOf(ref g, args[0])));
    String list = genRef(ref p, mut ref g, args[0]);
    if (f == "removeLast") {
        String make = "make" + toString(type);
        return temp(ref p, mut ref g, type, "(" + list + ")->len ? " + make + "_1(((" + item + " *)(" + list
                    + ")->p)[--(" + list + ")->len]) : " + make + "_0()");
    }
    if (f == "sort") {
        int item_type = inner(ref g, typeOf(ref g, args[0]));
        mut String order = "text";
        if (item_type != 7) { order = numberName(item_type); }
        emit(mut ref g, "mote_list_sort(" + list + ", sizeof(" + item + "), mote_order_" + order + ");");
        return "";
    }
    String x = genValue(ref p, mut ref g, args[1]);
    if (f == "add") {
        emit(mut ref g, "*(" + item + " *)mote_list_add(" + list + ", sizeof(" + item + ")) = " + x + ";");
        taken(mut ref g, ref x);
        return "";
    }
    if (f == "removeAt") {
        String name = fresh(mut ref g);
        emit(mut ref g, item + " " + name + "; mote_list_remove(" + list + ", " + x + ", sizeof(" + item + "), &" + name
             + ", " + line + ");");
        own(ref p, mut ref g, ref name, type);
        return name;
    }
    String y = genValue(ref p, mut ref g, args[2]);
    if (f == "swap") {
        emit(mut ref g, "mote_list_swap(" + list + ", " + x + ", " + y + ", sizeof(" + item + "), " + line + ");");
    } else {
        emit(mut ref g, "*(" + item + " *)mote_list_insert(" + list + ", " + x + ", sizeof(" + item + "), " + line
             + ") = " + y + ";");
        taken(mut ref g, ref y);
    }
    return "";
}

String genMapCall(ref Tree p, mut ref Gen g, int e, ref String f, ref List<int> args) {
    int type = typeOf(ref g, e);
    int map_type = typeOf(ref g, args[0]);
    int value = g.c.types.rows[map_type].b;
    String item = cType(ref g, value);
    String kind = textKey(ref g, map_type);
    String map = genRef(ref p, mut ref g, args[0]);
    if (f == "keys") {
        String key = cType(ref g, inner(ref g, map_type));
        String list = temp(ref p, mut ref g, type, "mote_list_sized((" + map + ")->len, sizeof(" + key + "))");
        mut String line = "for (int32_t i = 0, n = 0; i < (" + map + ")->used; i++) if ((" + map
            + ")->entries[i].live) ((" + key + " *)" + list + ".p)[n++] = ";
        if (isTextKey(ref g, map_type)) {
            line += "mote_string_copy(&(" + map + ")->entries[i].key.s);";
        } else {
            line += "(" + key + ")(" + map + ")->entries[i].key.n;";
        }
        emit(mut ref g, ref line);
        return list;
    }
    if (f == "put") {
        mut String key = "";
        mut String wrapped = "";
        if (isTextKey(ref g, map_type)) {
            key = genValue(ref p, mut ref g, args[1]);
            wrapped = "(mote_key){.s = " + key + "}";
        } else {
            wrapped = genKey(ref p, mut ref g, args[1], map_type);
        }
        String y = genValue(ref p, mut ref g, args[2]);
        String x = fresh(mut ref g);
        emit(mut ref g, item + " " + x + " = " + y + ";");      // a literal has no address
        emit(mut ref g, "mote_map_put(" + map + ", " + wrapped + ", " + kind + ", &" + x + ", &D" + toString(value)
             + ");");
        taken(mut ref g, ref y);
        if (key != "") { taken(mut ref g, ref key); }
        return "";
    }
    String key = genKey(ref p, mut ref g, args[1], map_type);
    String make = "make" + toString(type);
    if (f == "remove") {
        String out = fresh(mut ref g);
        emit(mut ref g, item + " " + out + ";");
        return temp(ref p, mut ref g, type, "mote_map_remove(" + map + ", " + key + ", " + kind + ", &" + out + ", sizeof("
                    + item + ")) ? " + make + "_1(" + out + ") : " + make + "_0()");
    }
    String found = fresh(mut ref g);
    emit(mut ref g, item + " *" + found + " = mote_map_find(" + map + ", " + key + ", " + kind + ", sizeof(" + item
         + "));");
    if (f == "has") { return temp(ref p, mut ref g, type, found + " != NULL"); }
    String result = temp(ref p, mut ref g, type, make + "_0()");
    emit(mut ref g, "if (" + found + ") {");
    if (genHolds(ref p, mut ref g, value)) {
        emit(mut ref g, item + " c; copy" + toString(value) + "(&c, " + found + "); " + result + " = " + make + "_1(c);");
    } else {
        emit(mut ref g, item + " c; c = *" + found + "; " + result + " = " + make + "_1(c);");
    }
    emit(mut ref g, "}");
    return result;
}

String genOptionCall(ref Tree p, mut ref Gen g, int e, ref String f, ref List<int> args) {
    int type = typeOf(ref g, e);
    String take = "take" + toString(typeOf(ref g, args[0])) + "_1(&";
    String option = genValue(ref p, mut ref g, args[0]);
    if (f == "orElse") {
        String other = genValue(ref p, mut ref g, args[1]);
        String result = fresh(mut ref g);
        String c = cType(ref g, type);
        emit(mut ref g, c + " " + result + ";");
        mut String line = "if (" + option + ".tag == 1) { " + result + " = " + take + option + ");";
        if (genHolds(ref p, mut ref g, type)) {
            String unused = fresh(mut ref g);
            line += " " + c + " " + unused + " = " + other + "; drop" + toString(type) + "(&" + unused + ");";
        }
        emit(mut ref g, line + " } else { " + result + " = " + other + "; }");
        taken(mut ref g, ref other);
        own(ref p, mut ref g, ref result, type);
        return result;
    }
    String message = genRef(ref p, mut ref g, args[1]);
    if (f == "orFail") {
        String make = "make" + toString(type);
        return temp(ref p, mut ref g, type, option + ".tag == 1 ? " + make + "_0(" + take + option + ")) : " + make
                    + "_1(mote_string_copy(" + message + "))");
    }
    emit(mut ref g, "if (" + option + ".tag == 0) mote_stop_text(" + lineText(ref p, e) + ", " + message + ");");
    return temp(ref p, mut ref g, type, take + option + ")");
}

// A call that may fail: C returns whether it worked, and stores either a value or a message.
String genFallible(ref Tree p, mut ref Gen g, int e, ref String f, ref List<int> args) {
    int type = typeOf(ref g, e);
    int out = inner(ref g, type);
    mut String x = "";
    if (args.length > 0) { x = genRef(ref p, mut ref g, args[0]) + ", "; }
    String value = fresh(mut ref g);
    String error = fresh(mut ref g);
    mut String c = cType(ref g, out);
    mut String cast = "";
    if (out == 1) {
        c = "int64_t";
        cast = "(int32_t)";
    }
    emit(mut ref g, c + " " + value + ";");
    emit(mut ref g, "mote_string " + error + ";");
    mut String call = "mote_parse_whole(" + x + "INT64_MIN, INT64_MAX, ";
    if (f == "readInput") { call = "mote_read_input("; }
    if (f == "readBytes") { call = "mote_read_bytes("; }
    if (f == "fromBytes") { call = "mote_from_bytes(" + x; }
    if (f == "parseDouble") { call = "mote_parse_double(" + x; }
    if (f == "parseInt") { call = "mote_parse_whole(" + x + "INT32_MIN, INT32_MAX, "; }
    String make = "make" + toString(type);
    return temp(ref p, mut ref g, type, call + "&" + value + ", &" + error + ") ? " + make + "_0(" + cast + value + ") : "
                + make + "_1(" + error + ")");
}

String genBuiltin(ref Tree p, mut ref Gen g, int e) {
    mut List<int> args = [];
    for (ref Item i : p.exprs[e].items) { add(mut ref args, i.value); }
    String f = copy(ref p.exprs[e].text);
    String line = lineText(ref p, e);
    int type = typeOf(ref g, e);
    mut int first = 0;
    if (args.length > 0) { first = typeOf(ref g, args[0]); }
    if (f == "print") {
        if (first == 7) {
            String x = genRef(ref p, mut ref g, args[0]);
            emit(mut ref g, "mote_print(" + x + ");");
        } else {
            String x = genValue(ref p, mut ref g, args[0]);
            emit(mut ref g, "mote_print_" + plainName(first) + "(" + x + ");");
        }
        return "";
    }
    if (f == "writeBytes") {
        String bytes = genRef(ref p, mut ref g, args[0]);
        emit(mut ref g, "mote_write(" + bytes + ");");
        return "";
    }
    if (f == "toString") {
        String x = genValue(ref p, mut ref g, args[0]);
        return temp(ref p, mut ref g, type, "mote_from_" + plainName(first) + "(" + x + ")");
    }
    if (f == "toInt" || f == "toLong" || f == "toDouble" || f == "toByte") {
        String x = genValue(ref p, mut ref g, args[0]);
        if (f == "toDouble") { return temp(ref p, mut ref g, type, "(double)" + x); }
        mut String range = "0, 255";
        if (f == "toInt") { range = "INT32_MIN, INT32_MAX"; }
        if (f == "toLong") { range = "INT64_MIN, INT64_MAX"; }
        mut String how = "mote_fit(";
        if (first == 3) { how = "mote_whole("; }
        return temp(ref p, mut ref g, type, "(" + cType(ref g, type) + ")" + how + x + ", " + range + ", " + line + ")");
    }
    if (f == "copy") {
        if (!isStored(ref p, args[0])) { return genValue(ref p, mut ref g, args[0]); }
        String from = genPlace(ref p, mut ref g, args[0]);
        return genCopy(ref p, mut ref g, type, ref from);
    }
    if (f == "stop") {
        String x = genRef(ref p, mut ref g, args[0]);
        emit(mut ref g, "mote_stop_text(" + line + ", " + x + ");");
        return "";
    }
    if (f == "add" || f == "insert" || f == "removeLast" || f == "removeAt" || f == "swap"
        || f == "sort") {
        return genListCall(ref p, mut ref g, e, ref f, ref args);
    }
    if (f == "put" || f == "get" || f == "has" || f == "remove" || f == "keys") {
        return genMapCall(ref p, mut ref g, e, ref f, ref args);
    }
    if (f == "orElse" || f == "orStop" || f == "orFail") { return genOptionCall(ref p, mut ref g, e, ref f, ref args); }
    if (kindOf(ref g.c.types, type) == "Result") { return genFallible(ref p, mut ref g, e, ref f, ref args); }

    String x = genRef(ref p, mut ref g, args[0]);
    if (f == "slice") {
        String start = genValue(ref p, mut ref g, args[1]);
        String end = genValue(ref p, mut ref g, args[2]);
        return temp(ref p, mut ref g, type, "mote_slice(" + x + ", " + start + ", " + end + ", " + line + ")");
    }
    mut String y = "";
    if (args.length > 1) { y = genRef(ref p, mut ref g, args[1]); }
    switch (ref f) {
        case "countBytes" -> { return temp(ref p, mut ref g, type, "(" + x + ")->len"); }
        case "countChars" -> { return temp(ref p, mut ref g, type, "mote_count_chars(" + x + ")"); }
        case "split" -> { return temp(ref p, mut ref g, type, "mote_split(" + x + ", " + y + ", " + line + ")"); }
        case "join" -> { return temp(ref p, mut ref g, type, "mote_join(" + x + ", " + y + ")"); }
        case "chars" -> { return temp(ref p, mut ref g, type, "mote_chars(" + x + ")"); }
        case "trim" -> { return temp(ref p, mut ref g, type, "mote_trim(" + x + ")"); }
        case "toBytes" -> { return temp(ref p, mut ref g, type, "mote_to_bytes(" + x + ")"); }
        default -> { }
    }
    String at = temp(ref p, mut ref g, 1, "mote_find(" + x + ", " + y + ")");
    String make = "make" + toString(type);
    return temp(ref p, mut ref g, type, at + " >= 0 ? " + make + "_1(" + at + ") : " + make + "_0()");
}

int genResult(ref Tree p, ref Gen g) { return g.c.types.written[p.decls[g.current].result]; }

String genCall(ref Tree p, mut ref Gen g, int e) {
    int f = calledFunction(ref p, ref g.c, e);
    if (f < 0) { return genBuiltin(ref p, mut ref g, e); }
    mut List<String> values = [];
    for (int n = 0; n < p.decls[f].params.length; n++) {
        int value = p.exprs[e].items[n].value;
        if (p.decls[f].params[n].mark == "ref" || p.decls[f].params[n].mark == "mut ref") {
            add(mut ref values, genRef(ref p, mut ref g, value));
        } else {
            add(mut ref values, genValue(ref p, mut ref g, value));
        }
    }
    allTaken(mut ref g, ref values);
    String call = "f_" + p.decls[f].name + "(" + join(ref values, ", ") + ")";
    int type = typeOf(ref g, e);
    if (type != 6) { return temp(ref p, mut ref g, type, ref call); }
    emit(mut ref g, call + ";");
    return "";
}

void leaveFunction(mut ref Gen g) {
    dropFrom(mut ref g, g.body);
    emit(mut ref g, "goto leave;");
}

String genTry(ref Tree p, mut ref Gen g, int e) {
    int left = p.exprs[e].left;
    String result = genValue(ref p, mut ref g, left);
    int from = typeOf(ref g, left);
    int to = genResult(ref p, ref g);
    String take = "take" + toString(from);
    emit(mut ref g, "if (" + result + ".tag == 1) {");
    emit(mut ref g, "result = make" + toString(to) + "_1(" + take + "_1(&" + result + "));");
    leaveFunction(mut ref g);
    emit(mut ref g, "}");
    if (typeOf(ref g, e) == 6) { return ""; }
    return temp(ref p, mut ref g, typeOf(ref g, e), take + "_0(&" + result + ")");
}

String genStored(ref Tree p, mut ref Gen g, int e) {
    int type = typeOf(ref g, e);
    String from = genPlace(ref p, mut ref g, e);
    String value = temp(ref p, mut ref g, type, ref from);
    if (genHolds(ref p, mut ref g, type)) { emit(mut ref g, "memset(&" + from + ", 0, sizeof " + from + ");"); }
    return value;
}

String genStruct(ref Tree p, mut ref Gen g, int e) {
    int type = typeOf(ref g, e);
    if (kindOf(ref g.c.types, type) == "Map") { return temp(ref p, mut ref g, type, "{0}"); }
    mut List<String> values = [];
    mut List<String> fields = [];
    for (ref Item i : p.exprs[e].items) {
        String value = genValue(ref p, mut ref g, i.value);
        add(mut ref fields, ".m_" + i.name + " = " + value);
        add(mut ref values, value);
    }
    allTaken(mut ref g, ref values);
    if (fields.length == 0) { return temp(ref p, mut ref g, type, "{0}"); }
    return temp(ref p, mut ref g, type, "{" + join(ref fields, ", ") + "}");
}

List<String> genItems(ref Tree p, mut ref Gen g, int e) {
    mut List<String> values = [];
    for (ref Item i : p.exprs[e].items) { add(mut ref values, genValue(ref p, mut ref g, i.value)); }
    allTaken(mut ref g, ref values);
    return values;
}

String genList(ref Tree p, mut ref Gen g, int e) {
    int type = typeOf(ref g, e);
    String item = cType(ref g, inner(ref g, type));
    List<String> values = genItems(ref p, mut ref g, e);
    if (values.length == 0) { return temp(ref p, mut ref g, type, "{0}"); }
    String list = temp(ref p, mut ref g, type,
                       "mote_list_sized(" + toString(values.length) + ", sizeof(" + item + "))");
    for (int i = 0; i < values.length; i++) {
        emit(mut ref g, "((" + item + " *)" + list + ".p)[" + toString(i) + "] = " + values[i] + ";");
    }
    return list;
}

String genUnary(ref Tree p, mut ref Gen g, int e) {
    int type = typeOf(ref g, e);
    String x = genValue(ref p, mut ref g, p.exprs[e].left);
    if (p.exprs[e].op == "!") { return temp(ref p, mut ref g, 5, "!" + x); }
    if (type == 3) { return temp(ref p, mut ref g, type, "-" + x); }
    return temp(ref p, mut ref g, type,
                "mote_sub_" + numberName(type) + "(0, " + x + ", " + lineText(ref p, e) + ")");
}

// Works out a value, and returns something that C can read later without any effect: a constant, or
// a variable that will not change. If it owns memory, whoever uses it must call `taken`.
String genPlain(ref Tree p, mut ref Gen g, int e) {
    int type = typeOf(ref g, e);
    switch (wholeLiteral(ref p, e)) {
        case Some(digits) -> { return numberLiteral(ref digits, type); }
        case None -> { }
    }
    switch (ref p.exprs[e].kind) {
        case "literal" -> {
            if (type == 7) { return textLiteral(ref p.exprs[e].text); }
            return withoutMarks(ref p.exprs[e].text);
        }
        case "call" -> { return genCall(ref p, mut ref g, e); }
        case "struct" -> { return genStruct(ref p, mut ref g, e); }
        case "case" -> {
            int which = findCase(ref p, ref g.c.types, type, ref p.exprs[e].text);
            List<String> values = genItems(ref p, mut ref g, e);
            return temp(ref p, mut ref g, type, "make" + toString(type) + "_" + toString(which) + "("
                        + join(ref values, ", ") + ")");
        }
        case "list" -> { return genList(ref p, mut ref g, e); }
        case "try" -> { return genTry(ref p, mut ref g, e); }
        case "unary" -> { return genUnary(ref p, mut ref g, e); }
        case "binary" -> { return genBinary(ref p, mut ref g, e); }
        default -> { return genStored(ref p, mut ref g, e); }
    }
}

String genValue(ref Tree p, mut ref Gen g, int e) {
    String value = genPlain(ref p, mut ref g, e);
    int to = g.c.expr_to[e];
    if (to == 0) { return value; }
    return "((" + cType(ref g, to) + ")" + value + ")";
}

// ---- Statements ----

// The braces around each step end the life of its variables in C, which keeps the stack small.
String genCondition(ref Tree p, mut ref Gen g, int e) {
    int owned = g.owned.length;
    String name = fresh(mut ref g);
    emit(mut ref g, "bool " + name + ";");
    emit(mut ref g, "{");
    String value = genValue(ref p, mut ref g, e);
    emit(mut ref g, name + " = " + value + ";");
    release(mut ref g, owned);
    emit(mut ref g, "}");
    return name;
}

// Gives names to the values that a case carries. `base` is the enum itself.
void genBindings(ref Tree p, mut ref Gen g, ref List<Name> names, int type, int which, ref String base, boolean lent) {
    for (int n = 0; n < names.length; n++) {
        String from = payload(ref p, mut ref g, type, which, n, ref base);
        String name = varName(mut ref g, ref names[n].text);
        int value = caseValue(ref p, ref g.c.types, type, which, n);
        if (lent) {
            emit(mut ref g, cType(ref g, value) + " *" + name + " = &" + from + ";");
        } else {
            emit(mut ref g, cType(ref g, value) + " " + name + " = " + from + ";");
            if (genHolds(ref p, mut ref g, value)) {
                emit(mut ref g, "memset(&" + from + ", 0, sizeof " + from + ");");
                own(ref p, mut ref g, ref name, value);
            }
        }
        addVar(mut ref g, ref names[n].text, ref name, value, lent);
    }
}

void genSwitch(ref Tree p, mut ref Gen g, ref Stmt s) {
    int e = s.value;
    int type = typeOf(ref g, e);
    int left = p.exprs[e].left;
    boolean lent = s.mark != "";
    boolean on_map = lent && p.exprs[e].kind == "index" && kindOf(ref g.c.types, typeOf(ref g, left)) == "Map";
    mut String value = "";
    if (on_map) {
        int map = typeOf(ref g, left);
        String from = genPlace(ref p, mut ref g, left);
        String key = genKey(ref p, mut ref g, p.exprs[e].right, map);
        String item = cType(ref g, g.c.types.rows[map].b);
        value = fresh(mut ref g);
        emit(mut ref g, item + " *" + value + " = mote_map_find(&" + from + ", " + key + ", " + textKey(ref g, map)
             + ", sizeof(" + item + "));");
    } else if (lent) {
        value = fresh(mut ref g);
        String from = genRef(ref p, mut ref g, e);
        emit(mut ref g, cType(ref g, type) + " *" + value + " = " + from + ";");
        value = "(*" + value + ")";
    } else {
        value = genValue(ref p, mut ref g, e);
        if (type == 7 && p.exprs[e].kind == "literal") { value = temp(ref p, mut ref g, type, copy(ref value)); }
    }
    int vars = g.vars.length;
    int owned = g.owned.length;
    for (int i = 0; i < s.arms.length; i++) {
        mut String start = "";
        if (i > 0) { start = "else "; }
        String text = copy(ref s.arms[i].text);
        if (s.arms[i].kind == "default") {
            emit(mut ref g, start + "{");
        } else if (on_map) {
            if (text == "None") { start += "if (!" + value + ") {"; } else { start += "if (" + value + ") {"; }
            emit(mut ref g, ref start);
            if (s.arms[i].names.length > 0) {
                int item = caseValue(ref p, ref g.c.types, type, 1, 0);
                String name = varName(mut ref g, ref s.arms[i].names[0].text);
                emit(mut ref g, cType(ref g, item) + " *" + name + " = " + value + ";");
                addVar(mut ref g, ref s.arms[i].names[0].text, ref name, item, true);
            }
        } else if (s.arms[i].kind == "case") {
            int which = findCase(ref p, ref g.c.types, type, ref text);
            emit(mut ref g, start + "if (" + value + ".tag == " + toString(which) + ") {");
            genBindings(ref p, mut ref g, ref s.arms[i].names, type, which, ref value, lent);
        } else if (type == 7) {
            emit(mut ref g, start + "if (mote_equal(&" + value + ", &" + textLiteral(ref text) + ")) {");
        } else if (type == 5) {
            emit(mut ref g, start + "if (" + value + " == " + text + ") {");
        } else {
            mut String digits = withoutMarks(ref text);
            if (s.arms[i].negative) { digits = "-" + digits; }
            emit(mut ref g, start + "if (" + value + " == " + numberLiteral(ref digits, type) + ") {");
        }
        genBlock(ref p, mut ref g, ref s.arms[i].body);
        release(mut ref g, owned);
        endVars(mut ref g, vars);
        emit(mut ref g, "}");
    }
}

// The body of a loop. `label` is where `continue` goes, or 0 for C's own.
void genLoopBody(ref Tree p, mut ref Gen g, ref List<Stmt> body, int label) {
    int loop = g.loop;
    int outer = g.loop_label;
    g.loop = g.owned.length;
    g.loop_label = label;
    genBlock(ref p, mut ref g, ref body);
    g.loop = loop;
    g.loop_label = outer;
}

void genCount(ref Tree p, mut ref Gen g, ref Stmt s) {
    int type = g.c.types.written[s.type];
    int vars = g.vars.length;
    int owned = g.owned.length;
    g.next += 1;
    int label = g.next;
    String name = varName(mut ref g, ref s.name);
    String start = genValue(ref p, mut ref g, s.value);
    emit(mut ref g, cType(ref g, type) + " " + name + " = " + start + ";");
    release(mut ref g, owned);
    addVar(mut ref g, ref s.name, ref name, type, false);
    emit(mut ref g, "for (;;) {");
    String condition = genCondition(ref p, mut ref g, s.condition);
    emit(mut ref g, "if (!" + condition + ") break;");
    emit(mut ref g, "{");
    genLoopBody(ref p, mut ref g, ref s.body, label);
    emit(mut ref g, "}");
    emit(mut ref g, "again" + toString(label) + ":;");
    emit(mut ref g, "{");
    mut String step = "1";
    if (s.step >= 0) { step = genValue(ref p, mut ref g, s.step); }
    emit(mut ref g, name + " = mote_" + operatorName(ref s.op) + "_" + numberName(type) + "(" + name + ", " + step + ", "
         + toString(lineOf(s.at)) + ");");
    release(mut ref g, owned);
    emit(mut ref g, "}");
    emit(mut ref g, "}");
    endVars(mut ref g, vars);
}

void genEach(ref Tree p, mut ref Gen g, ref Stmt s) {
    int item = g.c.types.written[s.type];
    int vars = g.vars.length;
    int owned = g.owned.length;
    boolean pointer = s.mark != "";
    String list = fresh(mut ref g);
    String i = fresh(mut ref g);
    String name = varName(mut ref g, ref s.name);
    String c = cType(ref g, item);
    if (pointer || isCopied(item)) {
        String x = genRef(ref p, mut ref g, s.value);
        emit(mut ref g, "mote_list *" + list + " = " + x + ";");
    } else {        // a variable of its own, which nothing else changes
        String x = genValue(ref p, mut ref g, s.value);
        emit(mut ref g, "mote_list *" + list + " = &" + x + ";");
    }
    emit(mut ref g, "for (int32_t " + i + " = 0; " + i + " < " + list + "->len; " + i + "++) {");
    int loop = g.loop;
    int outer = g.loop_label;
    g.loop = g.owned.length;
    g.loop_label = 0;
    String from = "((" + c + " *)" + list + "->p)[" + i + "]";
    int body = g.owned.length;
    if (pointer) {
        emit(mut ref g, c + " *" + name + " = &" + from + ";");
    } else {
        emit(mut ref g, c + " " + name + " = " + from + ";");
        if (genHolds(ref p, mut ref g, item)) {
            emit(mut ref g, "memset(&" + from + ", 0, sizeof(" + c + "));");
            own(ref p, mut ref g, ref name, item);
        }
    }
    addVar(mut ref g, ref s.name, ref name, item, pointer);
    genBlock(ref p, mut ref g, ref s.body);
    release(mut ref g, body);
    emit(mut ref g, "}");
    g.loop = loop;
    g.loop_label = outer;
    endVars(mut ref g, vars);
    release(mut ref g, owned);
}

void genDeclare(ref Tree p, mut ref Gen g, ref Stmt s) {
    int owned = g.owned.length;
    int type = g.c.types.written[s.type];
    String name = varName(mut ref g, ref s.name);
    emit(mut ref g, cType(ref g, type) + " " + name + ";");
    emit(mut ref g, "{");
    String value = genValue(ref p, mut ref g, s.value);
    emit(mut ref g, name + " = " + value + ";");
    taken(mut ref g, ref value);
    release(mut ref g, owned);
    emit(mut ref g, "}");
    own(ref p, mut ref g, ref name, type);
    addVar(mut ref g, ref s.name, ref name, type, false);
}

void genAssign(ref Tree p, mut ref Gen g, ref Stmt s) {
    String to = genPlace(ref p, mut ref g, s.target);
    int type = typeOf(ref g, s.target);
    if (s.op == "=") {
        String value = genValue(ref p, mut ref g, s.value);
        if (genHolds(ref p, mut ref g, type)) { emit(mut ref g, "drop" + toString(type) + "(&" + to + ");"); }
        emit(mut ref g, to + " = " + value + ";");
        taken(mut ref g, ref value);
    } else if (type == 7) {
        String x = genRef(ref p, mut ref g, s.value);
        emit(mut ref g, "mote_append(&" + to + ", " + x + ");");
    } else {
        String value = genValue(ref p, mut ref g, s.value);
        emit(mut ref g, to + " = mote_" + operatorName(ref s.op) + "_" + numberName(type) + "(" + to + ", " + value + ", "
             + toString(lineOf(s.at)) + ");");
    }
}

void genIf(ref Tree p, mut ref Gen g, ref Stmt s) {
    g.next += 1;
    String label = "end" + toString(g.next);        // jumping to the end keeps a long chain of `else if` flat in C
    mut boolean has_else = false;
    for (ref Arm a : s.arms) {
        if (a.kind == "else") {
            has_else = true;
            emit(mut ref g, "{");
        } else {
            String condition = genCondition(ref p, mut ref g, a.condition);
            emit(mut ref g, "if (" + condition + ") {");
        }
        genBlock(ref p, mut ref g, ref a.body);
        if (a.kind == "if") { emit(mut ref g, "goto " + label + ";"); }
        emit(mut ref g, "}");
    }
    if (!has_else) {
        emit(mut ref g, "{");
        emit(mut ref g, "}");
    }
    emit(mut ref g, label + ":;");
}

void genReturn(ref Tree p, mut ref Gen g, ref Stmt s) {
    if (s.value >= 0) {
        String value = genValue(ref p, mut ref g, s.value);
        emit(mut ref g, "result = " + value + ";");
        taken(mut ref g, ref value);
    }
    leaveFunction(mut ref g);
}

void genStatement(ref Tree p, mut ref Gen g, ref Stmt s) {
    int owned = g.owned.length;
    if (s.kind == "declare") {
        genDeclare(ref p, mut ref g, ref s);
        return;
    }
    if (s.kind == "if") {
        genIf(ref p, mut ref g, ref s);
        return;
    }
    if (s.kind == "while") {
        emit(mut ref g, "for (;;) {");
        String condition = genCondition(ref p, mut ref g, s.value);
        emit(mut ref g, "if (!" + condition + ") break;");
        genLoopBody(ref p, mut ref g, ref s.body, 0);
        emit(mut ref g, "}");
        return;
    }
    if (s.kind == "break" || s.kind == "continue") {
        dropFrom(mut ref g, g.loop);
        if (s.kind == "break") {
            emit(mut ref g, "break;");
        } else if (g.loop_label > 0) {
            emit(mut ref g, "goto again" + toString(g.loop_label) + ";");
        } else {
            emit(mut ref g, "continue;");
        }
        return;
    }
    emit(mut ref g, "{");
    switch (ref s.kind) {
        case "assign" -> { genAssign(ref p, mut ref g, ref s); }
        case "expr" -> { genValue(ref p, mut ref g, s.value); }
        case "count" -> { genCount(ref p, mut ref g, ref s); }
        case "each" -> { genEach(ref p, mut ref g, ref s); }
        case "switch" -> { genSwitch(ref p, mut ref g, ref s); }
        default -> {
            genReturn(ref p, mut ref g, ref s);
            while (g.owned.length > owned) { removeLast(mut ref g.owned); }
        }
    }
    release(mut ref g, owned);
    emit(mut ref g, "}");
}

void genBlock(ref Tree p, mut ref Gen g, ref List<Stmt> block) {
    int vars = g.vars.length;
    int owned = g.owned.length;
    for (ref Stmt s : block) { genStatement(ref p, mut ref g, ref s); }
    release(mut ref g, owned);
    endVars(mut ref g, vars);
}

// ---- Functions ----

void genContract(ref Tree p, mut ref Gen g, ref Contract k) {
    int vars = g.vars.length;
    int result = genResult(ref p, ref g);
    emit(mut ref g, "{");
    if (k.ensures_ && result != 6) { addVar(mut ref g, "result", "result", result, false); }
    if (k.only_case != "") {
        int which = findCase(ref p, ref g.c.types, result, ref k.only_case);
        emit(mut ref g, "if (result.tag == " + toString(which) + ") {");
        genBindings(ref p, mut ref g, ref k.names, result, which, "result", true);
    }
    String condition = genCondition(ref p, mut ref g, k.value);
    mut String broken = "\"broken-requires\", \"The caller did not meet a requirement.\"";
    if (k.ensures_) { broken = "\"broken-ensures\", \"The function did not keep its promise.\""; }
    emit(mut ref g, "if (!" + condition + ") mote_stop(" + toString(lineOf(k.at)) + ", " + broken + ");");
    if (k.only_case != "") { emit(mut ref g, "}"); }
    emit(mut ref g, "}");
    endVars(mut ref g, vars);
}

String genSignature(ref Tree p, ref Gen g, int f) {
    mut List<String> params = [];
    for (int n = 0; n < p.decls[f].params.length; n++) {
        String c = cType(ref g, g.c.types.written[p.decls[f].params[n].type]);
        if (p.decls[f].params[n].mark == "ref" || p.decls[f].params[n].mark == "mut ref") {
            add(mut ref params, c + " *p" + toString(n));
        } else {
            add(mut ref params, c + " p" + toString(n));
        }
    }
    if (params.length == 0) { add(mut ref params, "void"); }
    String result = cType(ref g, g.c.types.written[p.decls[f].result]);
    return "static " + result + " f_" + p.decls[f].name + "(" + join(ref params, ", ") + ")";
}

void genFunction(ref Tree p, mut ref Gen g, int f) {
    g.current = f;
    g.vars = [];
    g.owned = [];
    int result = genResult(ref p, ref g);
    emit(mut ref g, genSignature(ref p, ref g, f) + " {");
    emit(mut ref g, "mote_enter(" + toString(lineOf(p.decls[f].at)) + ");");
    if (result != 6) { emit(mut ref g, cType(ref g, result) + " result = {0};"); }
    for (int n = 0; n < p.decls[f].params.length; n++) {
        boolean lent = p.decls[f].params[n].mark == "ref" || p.decls[f].params[n].mark == "mut ref";
        String name = "p" + toString(n);
        int type = g.c.types.written[p.decls[f].params[n].type];
        addVar(mut ref g, ref p.decls[f].params[n].name, ref name, type, lent);
        if (!lent) { own(ref p, mut ref g, ref name, type); }
    }
    g.body = g.owned.length;
    for (ref Contract k : p.decls[f].contracts) {
        if (!k.ensures_) { genContract(ref p, mut ref g, ref k); }
    }
    emit(mut ref g, "{");
    genBlock(ref p, mut ref g, ref p.decls[f].body);
    emit(mut ref g, "}");
    emit(mut ref g, "leave:;");
    for (ref Contract k : p.decls[f].contracts) {
        if (k.ensures_) { genContract(ref p, mut ref g, ref k); }
    }
    release(mut ref g, 0);
    if (result != 6) { emit(mut ref g, "return result;"); }
    emit(mut ref g, "}");
}

String generate(ref Tree p, Checker c) {
    mut Gen g = Gen {
        c: c, vars: [], owned: [], next: 0, body: 0, loop: 0, loop_label: 0, current: -1, out: ""
    };
    emit(mut ref g, "// Written by the Mote compiler.");
    emit(mut ref g, "#include \"mote_runtime.h\"");
    genTypes(ref p, mut ref g);
    for (int f = 0; f < p.decls.length; f++) {
        if (p.decls[f].kind == "function") { emit(mut ref g, genSignature(ref p, ref g, f) + ";"); }
    }
    for (int f = 0; f < p.decls.length; f++) {
        if (p.decls[f].kind == "function") { genFunction(ref p, mut ref g, f); }
    }
    int main = orStop(get(ref g.c.functions, "main"), "the checker found `main`");
    int result = g.c.types.written[p.decls[main].result];
    emit(mut ref g, "static int start(void) {");
    if (result == 6) {
        emit(mut ref g, "f_main();");
    } else {
        emit(mut ref g, "T" + toString(result) + " r = f_main();");
        emit(mut ref g, "if (r.tag == 1) return mote_failed(&r.u.c1.f0);");
    }
    emit(mut ref g, "return 0;");
    emit(mut ref g, "}");
    g.out += "int main(void) { return mote_run(start); }";      // `print` adds the last new line
    return copy(ref g.out);
}

// ---- Native code, part 1: from the checked program to simple operations ----
// Each function becomes a list of operations on cells. A cell is a place in the function's frame: a
// number of 1, 4 or 8 bytes, or a block of memory that holds a larger value. A number in a cell is
// always complete: an `int` is a valid `long` too. Operands below 0 are constants.
//
// As in the generator for C, `owned` lists the values that own memory and have to be freed.

enum Op {
    Set,            // d = a
    Load,           // d = `x` bytes at `from`
    Store,          // `x` bytes at `to` = a
    Copy,           // `x` bytes from `from` to `to`
    Zero,           // `x` bytes at `to`
    Address,        // d = the address of `from`
    Global,         // d = the address of global number `x`
    Text,           // d = the address of the text at `x` in the data
    UnitAddress,    // d = the address of unit `x`
    Item,           // d = b + a * x
    Bounds,         // stops unless 0 <= a < b
    Add, Subtract, Multiply, Divide, Remainder,     // checked, for numbers of `x` bytes
    Wrap,           // d = a and b without checks; `x` is 0 multiply, 1 xor, 2 and, 3 shift right
    Real,           // d = a and b as `double`; `x` is 0 add, 1 subtract, 2 multiply, 3 divide
    RealRemainder,
    RealNegate,
    Compare,        // d = a and b compared; `x` is 0 ==, 1 !=, 2 <, 3 <=, 4 >, 5 >=
    RealCompare,
    Not,
    ToReal,
    ToWhole,        // stops unless the result fits in `x` bytes
    Fit,            // the same, from a whole number
    Label,          // number `x`
    Jump,
    JumpIf,         // to `x` if a is true
    JumpUnless,
    JumpCompare,    // to `x` if a and b compare as d says
    Call,           // d = the result of unit `x`, or -1 if there is none
    CallAddress,    // calls the address a
    System,         // d = the result of a system call
    CopyBytes,      // d = to, a = from, b = how many
    Fill,           // d = to, a = the byte, b = how many
    Return,         // a, unless it is -1
}

struct Spot {       // a place in memory: inside a cell, or behind the address that is in a cell
    int cell;
    boolean pointer;
    int offset;
}

struct Ins {
    Op op;
    int d;
    int a;
    int b;
    long x;
    Spot to;
    Spot from;
    int line;
    int depth;                  // how many loops it is in
    List<int> args;
}

struct Cell {
    int width;                  // 1, 4 or 8, or 0 for a block
    int size;
    int offset;                 // from the base of the frame
    boolean addressed;          // something may hold its address, so it must stay in memory
    boolean temporary;
}

struct NativeVar { String name; int type; Spot spot; }
struct NativeOwned { Spot spot; int type; }     // type 0 once something took it

// Something that becomes one function in the executable: a function of the program or the runtime, or
// one that drops or copies a type.
struct Unit { String kind; int id; int which; }

struct Native {
    Checker c;
    boolean linux;
    List<NativeVar> vars;
    List<NativeOwned> owned;
    List<Cell> cells;
    List<long> constants;
    List<Ins> code;
    int frame;                  // bytes in use now
    int most;                   // and at most
    int labels;
    int body;
    int loop;                   // `owned` items from here on belong to the body of the nearest loop
    int again;                  // labels
    int after;
    int leave;
    int depth;
    int line;                   // 0 in the runtime, whose lines mean nothing to anyone
    boolean quiet;
    int current;
    Spot result;
    List<Unit> units;
    Map<String, int> unit_ids;
    Map<String, int> texts;
    List<byte> data;
}

Spot noSpot() { return Spot { cell: -1, pointer: false, offset: 0 }; }
Spot inCell(int cell) { return Spot { cell: cell, pointer: false, offset: 0 }; }
Spot behind(int cell, int offset) { return Spot { cell: cell, pointer: true, offset: offset }; }
Spot moved(ref Spot s, int by) { return Spot { cell: s.cell, pointer: s.pointer, offset: s.offset + by }; }

void op(mut ref Native n, Op what, int d, int a, int b, long x) {
    add(mut ref n.code, Ins {
        op: what, d: d, a: a, b: b, x: x, to: noSpot(), from: noSpot(), line: n.line, depth: n.depth, args: []
    });
}

void opMemory(mut ref Native n, Op what, int d, int a, long x, ref Spot to, ref Spot from) {
    add(mut ref n.code, Ins {
        op: what, d: d, a: a, b: -1, x: x, to: copy(ref to), from: copy(ref from), line: n.line, depth: n.depth, args: []
    });
}

int newCell(mut ref Native n, int width, int size, boolean temporary) {
    n.frame += (size + 7) / 8 * 8;
    if (n.frame > n.most) { n.most = n.frame; }
    add(mut ref n.cells, Cell { width: width, size: size, offset: -n.frame, addressed: false, temporary: temporary });
    return n.cells.length - 1;
}

int newTemp(mut ref Native n) { return newCell(mut ref n, 8, 8, true); }

int constant(mut ref Native n, long value) {
    add(mut ref n.constants, value);
    return -n.constants.length;
}

int newLabel(mut ref Native n) {
    n.labels += 1;
    return n.labels;
}

void label(mut ref Native n, int l) { op(mut ref n, Op.Label, -1, -1, -1, l); }
void jump(mut ref Native n, int l) { op(mut ref n, Op.Jump, -1, -1, -1, l); }

// d = a. If the last operation made `a`, it makes `d` instead.
void set(mut ref Native n, int d, int a) {
    int last = n.code.length - 1;
    if (a >= 0 && last >= 0 && n.cells[a].temporary && n.code[last].d == a && n.code[last].op != Op.JumpCompare
        && n.code[last].op != Op.CopyBytes && n.code[last].op != Op.Fill) {
        n.code[last].d = d;
        return;
    }
    op(mut ref n, Op.Set, d, a, -1, 0);
}

// ---- How values lie in memory. See also runtime/runtime.mt ----

int widthOf(int type) {
    switch (type) {
        case 1 -> { return 4; }
        case 2 -> { return 8; }
        case 3 -> { return 8; }
        case 4 -> { return 1; }
        case 5 -> { return 1; }
        default -> { return 0; }
    }
}

int alignOf(ref Tree p, ref Native n, int type) {
    if (isCopied(type)) { return widthOf(type); }
    if (kindOf(ref n.c.types, type) != "struct") { return 8; }
    mut int most = 1;
    for (ref Param f : p.decls[n.c.types.rows[type].decl].params) {
        int align = alignOf(ref p, ref n, n.c.types.written[f.type]);
        if (align > most) { most = align; }
    }
    return most;
}

int roundUp(int size, int align) { return (size + align - 1) / align * align; }

// The size of the first `count` values from this list of types, with the gaps between them, if one of
// type `next` follows.
int spaceOf(ref Tree p, ref Native n, ref List<int> types, int count, int next) {
    mut int size = 0;
    for (int i = 0; i < count; i++) {
        size = roundUp(size, alignOf(ref p, ref n, types[i])) + sizeOf(ref p, ref n, types[i]);
    }
    if (next == 0) { return roundUp(size, 8); }
    return roundUp(size, alignOf(ref p, ref n, next));
}

List<int> fieldTypes(ref Tree p, ref Native n, int type) {
    mut List<int> types = [];
    for (ref Param f : p.decls[n.c.types.rows[type].decl].params) { add(mut ref types, n.c.types.written[f.type]); }
    return types;
}

List<int> caseTypes(ref Tree p, ref Native n, int type, int which) {
    mut List<int> types = [];
    for (int i = 0; i < caseSize(ref p, ref n.c.types, type, which); i++) {
        add(mut ref types, caseValue(ref p, ref n.c.types, type, which, i));
    }
    return types;
}

// A type that contains itself is never asked for here, except behind a block of its own.
int sizeOf(ref Tree p, ref Native n, int type) {
    if (isCopied(type)) { return widthOf(type); }
    String kind = kindOf(ref n.c.types, type);
    if (kind == "String" || kind == "List") { return 16; }
    if (kind == "Map") { return 40; }
    if (kind == "struct") {
        List<int> types = fieldTypes(ref p, ref n, type);
        int size = roundUp(spaceOf(ref p, ref n, ref types, types.length, 4), alignOf(ref p, ref n, type));
        if (size == 0) { return 1; }
        return size;
    }
    if (orElse(get(ref n.c.types.boxed, type), false)) { return 16; }
    mut int most = 0;
    for (int i = 0; i < caseCount(ref p, ref n.c.types, type); i++) {
        List<int> types = caseTypes(ref p, ref n, type, i);
        int size = spaceOf(ref p, ref n, ref types, types.length, 0);
        if (size > most) { most = size; }
    }
    return 8 + most;
}

boolean nativeHolds(ref Tree p, mut ref Native n, int type) { return holdsMemory(ref p, mut ref n.c.types, type); }
boolean nativeBoxed(ref Tree p, mut ref Native n, int type) { return isBoxed(ref p, mut ref n.c.types, type); }

// Value `k` of a case. The values follow the tag, or lie in a block whose address follows it.
Spot caseSpot(ref Tree p, mut ref Native n, int type, int which, int k, ref Spot base) {
    List<int> types = caseTypes(ref p, ref n, type, which);
    int offset = spaceOf(ref p, ref n, ref types, k, types[k]);
    if (nativeBoxed(ref p, mut ref n, type)) {
        int block = newTemp(mut ref n);
        opMemory(mut ref n, Op.Load, block, -1, 8, noSpot(), moved(ref base, 8));
        return behind(block, offset);
    }
    return moved(ref base, 8 + offset);
}

int blockSize(ref Tree p, ref Native n, int type, int which) {
    List<int> types = caseTypes(ref p, ref n, type, which);
    return spaceOf(ref p, ref n, ref types, types.length, 0);
}

// ---- Reading and writing memory ----

int load(ref Tree p, mut ref Native n, ref Spot from, int type) {
    if (isCopied(type)) {
        int t = newTemp(mut ref n);
        if (!from.pointer && n.cells[from.cell].width > 0) {
            op(mut ref n, Op.Set, t, from.cell, -1, 0);
        } else {
            opMemory(mut ref n, Op.Load, t, -1, widthOf(type), noSpot(), ref from);
        }
        return t;
    }
    int size = sizeOf(ref p, ref n, type);
    int block = newCell(mut ref n, 0, size, false);
    opMemory(mut ref n, Op.Copy, -1, -1, size, inCell(block), ref from);
    return block;
}

void store(ref Tree p, mut ref Native n, ref Spot to, int type, int value) {
    if (isCopied(type)) {
        if (!to.pointer && n.cells[to.cell].width > 0) {
            set(mut ref n, to.cell, value);
        } else {
            opMemory(mut ref n, Op.Store, -1, value, widthOf(type), ref to, noSpot());
        }
    } else if (type != 6 && type != 0) {
        opMemory(mut ref n, Op.Copy, -1, -1, sizeOf(ref p, ref n, type), ref to, inCell(value));
    }
}

int loadPart(mut ref Native n, ref Spot from, int offset, int width) {
    int t = newTemp(mut ref n);
    opMemory(mut ref n, Op.Load, t, -1, width, noSpot(), moved(ref from, offset));
    return t;
}

void storePart(mut ref Native n, ref Spot to, int offset, int width, int value) {
    opMemory(mut ref n, Op.Store, -1, value, width, moved(ref to, offset), noSpot());
}

void zero(ref Tree p, mut ref Native n, ref Spot to, int type) {
    opMemory(mut ref n, Op.Zero, -1, -1, sizeOf(ref p, ref n, type), ref to, noSpot());
}

int addressOf(mut ref Native n, ref Spot s) {
    if (s.pointer && s.offset == 0) { return s.cell; }
    if (!s.pointer) { n.cells[s.cell].addressed = true; }
    int t = newTemp(mut ref n);
    opMemory(mut ref n, Op.Address, t, -1, 0, noSpot(), ref s);
    return t;
}

// A place in memory for a value, so that it has an address.
int addressOfValue(mut ref Native n, int value, int type) {
    if (!isCopied(type)) { return addressOf(mut ref n, inCell(value)); }
    int cell = newCell(mut ref n, widthOf(type), 8, false);
    op(mut ref n, Op.Set, cell, value, -1, 0);
    return addressOf(mut ref n, inCell(cell));
}

// A variable or a result of this type: a cell for a number, or a block.
int cellFor(ref Tree p, mut ref Native n, int type) {
    if (isCopied(type)) { return newCell(mut ref n, widthOf(type), 8, false); }
    return newCell(mut ref n, 0, sizeOf(ref p, ref n, type), false);
}

// ---- Units and calls ----

int unitFor(mut ref Native n, String kind, int id, int which) {
    String key = kind + " " + toString(id) + " " + toString(which);
    switch (ref n.unit_ids[key]) {
        case Some(known) -> { return known; }
        case None -> { put(mut ref n.unit_ids, key, n.units.length); }
    }
    add(mut ref n.units, Unit { kind: kind, id: id, which: which });
    return n.units.length - 1;
}

int runtimeUnit(mut ref Native n, ref String name) {
    int f = orStop(get(ref n.c.functions, ref name), "the runtime has every function that is asked for");
    return unitFor(mut ref n, "function", f, 0);
}

int dropUnit(mut ref Native n, int type) {
    if (type == 7) { return runtimeUnit(mut ref n, "$dropText"); }
    return unitFor(mut ref n, "drop", type, 0);
}

int copyUnit(mut ref Native n, int type) {
    if (type == 7) { return runtimeUnit(mut ref n, "$copyText"); }
    return unitFor(mut ref n, "copy", type, 0);
}

int unitAddress(mut ref Native n, int unit) {
    int t = newTemp(mut ref n);
    op(mut ref n, Op.UnitAddress, t, -1, -1, unit);
    return t;
}

// The address of the function that drops or copies one value, or 0 if there is nothing to do.
int dropAddress(ref Tree p, mut ref Native n, int type) {
    if (!nativeHolds(ref p, mut ref n, type)) { return constant(mut ref n, 0); }
    int unit = dropUnit(mut ref n, type);
    return unitAddress(mut ref n, unit);
}

int copyAddress(ref Tree p, mut ref Native n, int type) {
    if (!nativeHolds(ref p, mut ref n, type)) { return constant(mut ref n, 0); }
    int unit = copyUnit(mut ref n, type);
    return unitAddress(mut ref n, unit);
}

// Calls a unit. A larger result is written where the first argument says, so its block is made here.
int callUnit(ref Tree p, mut ref Native n, int unit, ref List<int> given, int type) {
    mut List<int> args = copy(ref given);
    mut int result = -1;
    if (isCopied(type)) {
        result = newTemp(mut ref n);
    } else if (type != 6) {
        result = cellFor(ref p, mut ref n, type);
        insert(mut ref args, 0, addressOf(mut ref n, inCell(result)));
    }
    mut int d = -1;
    if (isCopied(type)) { d = result; }
    add(mut ref n.code, Ins {
        op: Op.Call, d: d, a: -1, b: -1, x: unit, to: noSpot(), from: noSpot(), line: n.line, depth: n.depth, args: args
    });
    return result;
}

int callRuntime(ref Tree p, mut ref Native n, ref String name, ref List<int> args, int type) {
    int unit = runtimeUnit(mut ref n, ref name);
    return callUnit(ref p, mut ref n, unit, ref args, type);
}

// ---- Values that own memory ----

void nativeOwn(ref Tree p, mut ref Native n, ref Spot spot, int type) {
    if (nativeHolds(ref p, mut ref n, type)) {
        add(mut ref n.owned, NativeOwned { spot: copy(ref spot), type: type });
    }
}

void nativeTaken(mut ref Native n, int cell) {
    for (int i = n.owned.length - 1; i >= 0; i--) {
        if (n.owned[i].spot.cell == cell && !n.owned[i].spot.pointer && n.owned[i].type != 0) {
            n.owned[i].type = 0;
            return;
        }
    }
}

void dropSpot(ref Tree p, mut ref Native n, ref Spot spot, int type) {
    int address = addressOf(mut ref n, ref spot);
    int unit = dropUnit(mut ref n, type);
    callUnit(ref p, mut ref n, unit, [address], 6);
}

void nativeDropFrom(ref Tree p, mut ref Native n, int first) {
    for (int i = n.owned.length - 1; i >= first; i--) {
        int type = n.owned[i].type;
        if (type != 0) {
            Spot spot = copy(ref n.owned[i].spot);
            dropSpot(ref p, mut ref n, ref spot, type);
        }
    }
}

void nativeRelease(ref Tree p, mut ref Native n, int first) {
    nativeDropFrom(ref p, mut ref n, first);
    while (n.owned.length > first) { removeLast(mut ref n.owned); }
}

// A new value, which this statement owns until something takes it.
int fresh2(ref Tree p, mut ref Native n, int value, int type) {
    if (!isCopied(type)) { nativeOwn(ref p, mut ref n, inCell(value), type); }
    return value;
}

void copyInto(ref Tree p, mut ref Native n, ref Spot to, ref Spot from, int type) {
    if (nativeHolds(ref p, mut ref n, type)) {
        int a = addressOf(mut ref n, ref to);
        int b = addressOf(mut ref n, ref from);
        int unit = copyUnit(mut ref n, type);
        callUnit(ref p, mut ref n, unit, [a, b], 6);
    } else {
        opMemory(mut ref n, Op.Copy, -1, -1, sizeOf(ref p, ref n, type), ref to, ref from);
    }
}

int copyValue(ref Tree p, mut ref Native n, ref Spot from, int type) {
    if (!nativeHolds(ref p, mut ref n, type)) { return load(ref p, mut ref n, ref from, type); }
    int to = cellFor(ref p, mut ref n, type);
    copyInto(ref p, mut ref n, inCell(to), ref from, type);
    return to;
}

// Writes an enum value with these contents.
void makeInto(ref Tree p, mut ref Native n, ref Spot to, int type, int which, ref List<int> values) {
    int fixed = constant(mut ref n, which);
    storePart(mut ref n, ref to, 0, 4, fixed);
    if (values.length > 0 && nativeBoxed(ref p, mut ref n, type)) {
        int size = constant(mut ref n, blockSize(ref p, ref n, type, which));
        int block = callRuntime(ref p, mut ref n, "$allocate", [size], 2);
        storePart(mut ref n, ref to, 8, 8, block);
    }
    for (int k = 0; k < values.length; k++) {
        Spot place = caseSpot(ref p, mut ref n, type, which, k, ref to);
        int value = caseValue(ref p, ref n.c.types, type, which, k);
        store(ref p, mut ref n, ref place, value, values[k]);
    }
}

int makeCase(ref Tree p, mut ref Native n, int type, int which, ref List<int> values) {
    int block = cellFor(ref p, mut ref n, type);
    makeInto(ref p, mut ref n, inCell(block), type, which, ref values);
    return block;
}

// Takes the only value out of a case of an `Option` or a `Result`, and leaves zeros.
int takeCase(ref Tree p, mut ref Native n, int type, int which, ref Spot from) {
    int value_type = caseValue(ref p, ref n.c.types, type, which, 0);
    Spot place = caseSpot(ref p, mut ref n, type, which, 0, ref from);
    int value = load(ref p, mut ref n, ref place, value_type);
    if (nativeBoxed(ref p, mut ref n, type)) {
        int size = constant(mut ref n, blockSize(ref p, ref n, type, which));
        callRuntime(ref p, mut ref n, "$free", [place.cell, size], 6);
    }
    zero(ref p, mut ref n, ref from, type);
    return value;
}

// ---- Expressions ----

int nativeType(ref Native n, int e) { return n.c.expr_type[e]; }

void atLine(ref Tree p, mut ref Native n, int e) {
    if (!n.quiet) { n.line = lineOf(p.exprs[e].at); }
}

int nativeVar(ref Native n, ref String name) {
    for (int i = n.vars.length - 1; i >= 0; i--) {
        if (n.vars[i].name == name) { return i; }
    }
    stop("the checker found every variable");
}

void addNativeVar(mut ref Native n, ref String name, int type, ref Spot spot) {
    add(mut ref n.vars, NativeVar { name: copy(ref name), type: type, spot: copy(ref spot) });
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
int textAddress(mut ref Native n, ref String source) {
    mut int at = orElse(get(ref n.texts, ref source), -1);
    if (at < 0) {
        List<byte> bytes = literalBytes(ref source);
        at = n.data.length;
        put(mut ref n.texts, copy(ref source), at);
        addNumber(mut ref n.data, dataBase(n.linux) + at + 16, 8);
        addNumber(mut ref n.data, bytes.length, 8);
        for (byte b : bytes) { add(mut ref n.data, b); }
        while (n.data.length % 8 != 0) { add(mut ref n.data, 0); }
    }
    int t = newTemp(mut ref n);
    op(mut ref n, Op.Text, t, -1, -1, at);
    return t;
}

boolean isText(ref Tree p, ref Native n, int e) { return p.exprs[e].kind == "literal" && nativeType(ref n, e) == 7; }

Spot nativePlace(ref Tree p, mut ref Native n, int e) {
    if (p.exprs[e].kind == "name") {
        int v = nativeVar(ref n, ref p.exprs[e].text);
        return copy(ref n.vars[v].spot);
    }
    if (isText(ref p, ref n, e)) {
        int address = textAddress(mut ref n, ref p.exprs[e].text);
        return behind(address, 0);
    }
    if (!isStored(ref p, e)) {
        int value = nativeValue(ref p, mut ref n, e);
        return inCell(value);
    }
    int left = p.exprs[e].left;
    int type = nativeType(ref n, left);
    Spot base = nativePlace(ref p, mut ref n, left);
    if (p.exprs[e].kind == "field") {
        String kind = kindOf(ref n.c.types, type);
        if (kind == "Map") { return moved(ref base, 32); }
        if (kind != "struct") { return moved(ref base, 8); }
        List<int> types = fieldTypes(ref p, ref n, type);
        mut int k = 0;
        for (int i = 0; i < types.length; i++) {
            if (p.decls[n.c.types.rows[type].decl].params[i].name == p.exprs[e].text) { k = i; }
        }
        return moved(ref base, spaceOf(ref p, ref n, ref types, k, types[k]));
    }
    int index = nativeDirect(ref p, mut ref n, p.exprs[e].right);
    int length = loadPart(mut ref n, ref base, 8, 4);
    atLine(ref p, mut ref n, e);
    op(mut ref n, Op.Bounds, -1, index, length, 0);
    int start = loadPart(mut ref n, ref base, 0, 8);
    int item = newTemp(mut ref n);
    op(mut ref n, Op.Item, item, index, start, sizeOf(ref p, ref n, nativeType(ref n, e)));
    return behind(item, 0);
}

// The address of a value that is only looked at.
int nativeRef(ref Tree p, mut ref Native n, int e) {
    if (isText(ref p, ref n, e) || (isStored(ref p, e) && n.c.expr_to[e] == 0)) {
        Spot place = nativePlace(ref p, mut ref n, e);
        return addressOf(mut ref n, ref place);
    }
    int value = nativeValue(ref p, mut ref n, e);
    return addressOfValue(mut ref n, value, valueType(ref n.c, e));
}

boolean hasCall(ref Tree p, int e) {
    if (e < 0) { return false; }
    if (p.exprs[e].kind == "call") { return true; }
    for (ref Item i : p.exprs[e].items) {
        if (hasCall(ref p, i.value)) { return true; }
    }
    return hasCall(ref p, p.exprs[e].left) || hasCall(ref p, p.exprs[e].right);
}

// The value of an expression that is used before anything else can happen. A variable that is a number
// need not be copied then.
int nativeDirect(ref Tree p, mut ref Native n, int e) {
    if (p.exprs[e].kind == "name" && n.c.expr_to[e] == 0 && isCopied(nativeType(ref n, e))) {
        int v = nativeVar(ref n, ref p.exprs[e].text);
        if (!n.vars[v].spot.pointer && n.cells[n.vars[v].spot.cell].width > 0) { return n.vars[v].spot.cell; }
    }
    return nativeValue(ref p, mut ref n, e);
}

// The left one of two operands.
int nativeLeft(ref Tree p, mut ref Native n, int e, int right) {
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
void nativeJump(ref Tree p, mut ref Native n, int e, boolean want, int target) {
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
                int skip = newLabel(mut ref n);
                nativeJump(ref p, mut ref n, l, decides, skip);
                nativeJump(ref p, mut ref n, r, want, target);
                label(mut ref n, skip);
            }
            return;
        }
        int type = valueType(ref n.c, l);
        if (isCopied(type) && type != 3 && valueType(ref n.c, r) != 3) {
            int a = nativeLeft(ref p, mut ref n, l, r);
            int b = nativeDirect(ref p, mut ref n, r);
            mut int how = comparison(ref o);
            if (n.owned.length == owned) {
                if (!want) {
                    if (how < 2) { how = 1 - how; } else { how = 7 - how; }
                }
                op(mut ref n, Op.JumpCompare, how, a, b, target);
                return;
            }
            int t = newTemp(mut ref n);
            op(mut ref n, Op.Compare, t, a, b, how);
            nativeRelease(ref p, mut ref n, owned);
            jumpOn(mut ref n, t, want, target);
            return;
        }
    }
    mut int value = nativeDirect(ref p, mut ref n, e);
    nativeRelease(ref p, mut ref n, owned);
    if (value < 0) {
        int t = newTemp(mut ref n);
        op(mut ref n, Op.Set, t, value, -1, 0);
        value = t;
    }
    jumpOn(mut ref n, value, want, target);
}

void jumpOn(mut ref Native n, int value, boolean want, int target) {
    if (want) {
        op(mut ref n, Op.JumpIf, -1, value, -1, target);
    } else {
        op(mut ref n, Op.JumpUnless, -1, value, -1, target);
    }
}

int nativeLogic(ref Tree p, mut ref Native n, int e) {
    int t = newCell(mut ref n, 1, 8, false);
    int done = newLabel(mut ref n);
    boolean decides = p.exprs[e].op == "||";
    int first = nativeValue(ref p, mut ref n, p.exprs[e].left);
    set(mut ref n, t, first);
    jumpOn(mut ref n, t, decides, done);
    int owned = n.owned.length;
    int second = nativeValue(ref p, mut ref n, p.exprs[e].right);
    set(mut ref n, t, second);
    nativeRelease(ref p, mut ref n, owned);
    label(mut ref n, done);
    return t;
}

void arithmetic(mut ref Native n, ref String o, int d, int a, int b, int type) {
    String kind = operatorName(ref o);
    if (type == 3) {
        if (kind == "add") { op(mut ref n, Op.Real, d, a, b, 0); }
        if (kind == "sub") { op(mut ref n, Op.Real, d, a, b, 1); }
        if (kind == "mul") { op(mut ref n, Op.Real, d, a, b, 2); }
        if (kind == "div") { op(mut ref n, Op.Real, d, a, b, 3); }
        if (kind == "rem") { op(mut ref n, Op.RealRemainder, d, a, b, 0); }
        return;
    }
    int width = widthOf(type);
    if (kind == "add") { op(mut ref n, Op.Add, d, a, b, width); }
    if (kind == "sub") { op(mut ref n, Op.Subtract, d, a, b, width); }
    if (kind == "mul") { op(mut ref n, Op.Multiply, d, a, b, width); }
    if (kind == "div") { op(mut ref n, Op.Divide, d, a, b, width); }
    if (kind == "rem") { op(mut ref n, Op.Remainder, d, a, b, width); }
}

int nativeBinary(ref Tree p, mut ref Native n, int e) {
    int l = p.exprs[e].left;
    int r = p.exprs[e].right;
    String o = copy(ref p.exprs[e].op);
    if (o == "&&" || o == "||") { return nativeLogic(ref p, mut ref n, e); }
    int type = nativeType(ref n, l);
    int how = comparison(ref o);
    if (type == 7) {
        if (o == "+" && !isStored(ref p, l) && p.exprs[l].kind != "literal") {
            int left = nativeValue(ref p, mut ref n, l);        // nobody else has this text, so add to it
            int right = nativeRef(ref p, mut ref n, r);
            int address = addressOf(mut ref n, inCell(left));
            callRuntime(ref p, mut ref n, "$append", [address, right], 6);
            return left;
        }
        int a = nativeRef(ref p, mut ref n, l);
        int b = nativeRef(ref p, mut ref n, r);
        if (o == "+") {
            int joined = callRuntime(ref p, mut ref n, "$concat", [a, b], 7);
            return fresh2(ref p, mut ref n, joined, 7);
        }
        if (how < 2) {
            int same = callRuntime(ref p, mut ref n, "$equal", [a, b], 5);
            if (how == 0) { return same; }
            int t = newTemp(mut ref n);
            op(mut ref n, Op.Not, t, same, -1, 0);
            return t;
        }
        int order = callRuntime(ref p, mut ref n, "$compare", [a, b], 1);
        int t = newTemp(mut ref n);
        int fixed = constant(mut ref n, 0);
        op(mut ref n, Op.Compare, t, order, fixed, how);
        return t;
    }
    if (kindOf(ref n.c.types, type) == "enum") {
        Spot left = nativePlace(ref p, mut ref n, l);
        int a = loadPart(mut ref n, ref left, 0, 4);
        Spot right = nativePlace(ref p, mut ref n, r);
        int b = loadPart(mut ref n, ref right, 0, 4);
        int t = newTemp(mut ref n);
        op(mut ref n, Op.Compare, t, a, b, how);
        return t;
    }
    int a = nativeLeft(ref p, mut ref n, l, r);
    int b = nativeDirect(ref p, mut ref n, r);
    int t = newTemp(mut ref n);
    atLine(ref p, mut ref n, e);
    if (how < 0) {
        arithmetic(mut ref n, ref o, t, a, b, nativeType(ref n, e));
    } else if (valueType(ref n.c, l) == 3 || valueType(ref n.c, r) == 3) {
        op(mut ref n, Op.RealCompare, t, a, b, how);
    } else {
        op(mut ref n, Op.Compare, t, a, b, how);
    }
    return t;
}

// ---- Calls to built-in functions ----

int nativeInner(ref Native n, int type) { return n.c.types.rows[type].a; }

int lineConstant(ref Tree p, mut ref Native n, int e) {
    atLine(ref p, mut ref n, e);
    return constant(mut ref n, n.line);
}

int nativeListCall(ref Tree p, mut ref Native n, int e, ref String f, ref List<int> args) {
    int type = nativeType(ref n, e);
    int item = nativeInner(ref n, nativeType(ref n, args[0]));
    int item_size = sizeOf(ref p, ref n, item);
    int size = constant(mut ref n, item_size);
    int list = nativeRef(ref p, mut ref n, args[0]);
    if (f == "sort") {
        int fixed = constant(mut ref n, item);
        callRuntime(ref p, mut ref n, "$sortList", [list, size, fixed], 6);
        return -1;
    }
    if (f == "removeLast") {
        int result = cellFor(ref p, mut ref n, type);
        int none = newLabel(mut ref n);
        int done = newLabel(mut ref n);
        int length = loadPart(mut ref n, behind(list, 0), 8, 4);
        op(mut ref n, Op.JumpUnless, -1, length, -1, none);
        int last = newTemp(mut ref n);
        int fixed = constant(mut ref n, 1);
        op(mut ref n, Op.Subtract, last, length, fixed, 4);
        storePart(mut ref n, behind(list, 0), 8, 4, last);
        int start = loadPart(mut ref n, behind(list, 0), 0, 8);
        int from = newTemp(mut ref n);
        op(mut ref n, Op.Item, from, last, start, item_size);
        int value = load(ref p, mut ref n, behind(from, 0), item);
        makeInto(ref p, mut ref n, inCell(result), type, 1, [value]);
        jump(mut ref n, done);
        label(mut ref n, none);
        makeInto(ref p, mut ref n, inCell(result), type, 0, []);
        label(mut ref n, done);
        return fresh2(ref p, mut ref n, result, type);
    }
    int x = nativeValue(ref p, mut ref n, args[1]);
    if (f == "add") {
        int to = callRuntime(ref p, mut ref n, "$addPlace", [list, size], 2);
        store(ref p, mut ref n, behind(to, 0), item, x);
        nativeTaken(mut ref n, x);
        return -1;
    }
    if (f == "removeAt") {
        int out = cellFor(ref p, mut ref n, type);
        int address = addressOf(mut ref n, inCell(out));
        int line = lineConstant(ref p, mut ref n, e);
        callRuntime(ref p, mut ref n, "$takeOut", [list, x, size, address, line], 6);
        return fresh2(ref p, mut ref n, out, type);
    }
    int y = nativeValue(ref p, mut ref n, args[2]);
    int line = lineConstant(ref p, mut ref n, e);
    if (f == "swap") {
        callRuntime(ref p, mut ref n, "$swap", [list, x, y, size, line], 6);
    } else {
        int to = callRuntime(ref p, mut ref n, "$insertPlace", [list, x, size, line], 2);
        store(ref p, mut ref n, behind(to, 0), item, y);
        nativeTaken(mut ref n, y);
    }
    return -1;
}

// The address of a key: of a String, or of a number that fills 8 bytes.
int nativeKey(ref Tree p, mut ref Native n, int e, int map) {
    if (nativeInner(ref n, map) == 7) { return nativeRef(ref p, mut ref n, e); }
    int value = nativeValue(ref p, mut ref n, e);
    return addressOfValue(mut ref n, value, 2);
}

int isTextMap(mut ref Native n, int map) {
    if (nativeInner(ref n, map) == 7) { return constant(mut ref n, 1); }
    return constant(mut ref n, 0);
}

int nativeMapCall(ref Tree p, mut ref Native n, int e, ref String f, ref List<int> args) {
    int type = nativeType(ref n, e);
    int map_type = nativeType(ref n, args[0]);
    int key_type = nativeInner(ref n, map_type);
    int value_type = n.c.types.rows[map_type].b;
    int size = constant(mut ref n, sizeOf(ref p, ref n, value_type));
    int text = isTextMap(mut ref n, map_type);
    int map = nativeRef(ref p, mut ref n, args[0]);
    if (f == "keys") {
        int list = cellFor(ref p, mut ref n, type);
        int to = addressOf(mut ref n, inCell(list));
        int key_size = constant(mut ref n, sizeOf(ref p, ref n, key_type));
        callRuntime(ref p, mut ref n, "$keys", [to, map, text, key_size], 6);
        return fresh2(ref p, mut ref n, list, type);
    }
    if (f == "put") {
        int key = nativeValue(ref p, mut ref n, args[1]);
        mut int kept = 2;
        if (key_type == 7) { kept = 7; }
        int key_address = addressOfValue(mut ref n, key, kept);
        int value = nativeValue(ref p, mut ref n, args[2]);
        int value_address = addressOfValue(mut ref n, value, value_type);
        int drop = dropAddress(ref p, mut ref n, value_type);
        callRuntime(ref p, mut ref n, "$put", [map, key_address, text, value_address, size, drop], 6);
        nativeTaken(mut ref n, value);
        nativeTaken(mut ref n, key);
        return -1;
    }
    int key = nativeKey(ref p, mut ref n, args[1], map_type);
    if (f == "has") {
        int found = callRuntime(ref p, mut ref n, "$mapFind", [map, key, text, size], 2);
        int t = newTemp(mut ref n);
        int fixed = constant(mut ref n, 0);
        op(mut ref n, Op.Compare, t, found, fixed, 1);
        return t;
    }
    int result = cellFor(ref p, mut ref n, type);
    int none = newLabel(mut ref n);
    int done = newLabel(mut ref n);
    mut int value = -1;
    if (f == "remove") {
        value = cellFor(ref p, mut ref n, value_type);
        int out = addressOf(mut ref n, inCell(value));
        int good = callRuntime(ref p, mut ref n, "$remove", [map, key, text, out, size], 5);
        op(mut ref n, Op.JumpUnless, -1, good, -1, none);
    } else {
        int found = callRuntime(ref p, mut ref n, "$mapFind", [map, key, text, size], 2);
        op(mut ref n, Op.JumpUnless, -1, found, -1, none);
        value = copyValue(ref p, mut ref n, behind(found, 0), value_type);
    }
    makeInto(ref p, mut ref n, inCell(result), type, 1, [value]);
    jump(mut ref n, done);
    label(mut ref n, none);
    makeInto(ref p, mut ref n, inCell(result), type, 0, []);
    label(mut ref n, done);
    return fresh2(ref p, mut ref n, result, type);
}

int nativeOptionCall(ref Tree p, mut ref Native n, int e, ref String f, ref List<int> args) {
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
    int result = cellFor(ref p, mut ref n, type);
    int none = newLabel(mut ref n);
    int done = newLabel(mut ref n);
    int tag = loadPart(mut ref n, inCell(option), 0, 4);
    op(mut ref n, Op.JumpUnless, -1, tag, -1, none);
    int value = takeCase(ref p, mut ref n, option_type, 1, inCell(option));
    if (f == "orFail") {
        makeInto(ref p, mut ref n, inCell(result), type, 0, [value]);
    } else {
        store(ref p, mut ref n, inCell(result), type, value);
    }
    if (f == "orElse" && nativeHolds(ref p, mut ref n, type)) { dropSpot(ref p, mut ref n, inCell(other), type); }
    jump(mut ref n, done);
    label(mut ref n, none);
    if (f == "orElse") { store(ref p, mut ref n, inCell(result), type, other); }
    if (f == "orStop") { callRuntime(ref p, mut ref n, "$stop", [other, line], 6); }
    if (f == "orFail") {
        int message = copyValue(ref p, mut ref n, behind(other, 0), 7);
        makeInto(ref p, mut ref n, inCell(result), type, 1, [message]);
    }
    label(mut ref n, done);
    if (f == "orElse") { nativeTaken(mut ref n, other); }
    return fresh2(ref p, mut ref n, result, type);
}

// The operations that only the runtime can name.
int nativeRaw(ref Tree p, mut ref Native n, int e, ref String f, ref List<int> args) {
    if (f == "$address") { return nativeRef(ref p, mut ref n, args[0]); }
    if (f == "$linux") {
        if (n.linux) { return constant(mut ref n, 1); }
        return constant(mut ref n, 0);
    }
    if (f == "$handler") {
        int unit = runtimeUnit(mut ref n, "$timeUp");
        return unitAddress(mut ref n, unit);
    }
    mut List<int> values = [];
    for (int a : args) {
        mut int value = nativeValue(ref p, mut ref n, a);
        if (value < 0 && values.length == 0 && (slice(ref f, 1, 3) == "lo" || slice(ref f, 1, 3) == "st")) {
            int t = newTemp(mut ref n);             // an address must be in a cell
            op(mut ref n, Op.Set, t, value, -1, 0);
            value = t;
        }
        add(mut ref values, value);
    }
    if (f == "$bits" || f == "$real") { return values[0]; }
    int t = newTemp(mut ref n);
    switch (ref f) {
        case "$load1" -> { opMemory(mut ref n, Op.Load, t, -1, 1, noSpot(), behind(values[0], 0)); }
        case "$load4" -> { opMemory(mut ref n, Op.Load, t, -1, 4, noSpot(), behind(values[0], 0)); }
        case "$load8" -> { opMemory(mut ref n, Op.Load, t, -1, 8, noSpot(), behind(values[0], 0)); }
        case "$store1" -> { storePart(mut ref n, behind(values[0], 0), 0, 1, values[1]); }
        case "$store4" -> { storePart(mut ref n, behind(values[0], 0), 0, 4, values[1]); }
        case "$store8" -> { storePart(mut ref n, behind(values[0], 0), 0, 8, values[1]); }
        case "$copy" -> { op(mut ref n, Op.CopyBytes, values[0], values[1], values[2], 0); }
        case "$fill" -> { op(mut ref n, Op.Fill, values[0], values[1], values[2], 0); }
        case "$mul" -> { op(mut ref n, Op.Wrap, t, values[0], values[1], 0); }
        case "$xor" -> { op(mut ref n, Op.Wrap, t, values[0], values[1], 1); }
        case "$and" -> { op(mut ref n, Op.Wrap, t, values[0], values[1], 2); }
        case "$shift" -> { op(mut ref n, Op.Wrap, t, values[0], values[1], 3); }
        case "$global" -> { op(mut ref n, Op.Global, t, -1, -1, n.constants[-1 - values[0]]); }
        default -> {
            mut Op what = Op.System;
            mut int address = -1;
            if (f == "$call") {
                what = Op.CallAddress;
                address = removeAt(mut ref values, 0);
            }
            add(mut ref n.code, Ins {
                op: what, d: t, a: address, b: -1, x: 0, to: noSpot(), from: noSpot(), line: 0, depth: n.depth,
                args: values
            });
        }
    }
    return t;
}

int nativeConvert(ref Tree p, mut ref Native n, int e, int a) {
    int from = valueType(ref n.c, a);
    int to = nativeType(ref n, e);
    int value = nativeValue(ref p, mut ref n, a);
    atLine(ref p, mut ref n, e);
    if (from == to || (from != 3 && (to == 2 || (to == 1 && from == 4)))) { return value; }
    int t = newTemp(mut ref n);
    if (to == 3) {
        op(mut ref n, Op.ToReal, t, value, -1, 0);
    } else if (from == 3) {
        op(mut ref n, Op.ToWhole, t, value, -1, widthOf(to));
    } else {
        op(mut ref n, Op.Fit, t, value, -1, widthOf(to));
    }
    return t;
}

int nativeBuiltin(ref Tree p, mut ref Native n, int e) {
    mut List<int> args = [];
    for (ref Item i : p.exprs[e].items) { add(mut ref args, i.value); }
    String f = copy(ref p.exprs[e].text);
    int type = nativeType(ref n, e);
    if (slice(ref f, 0, 1) == "$") { return nativeRaw(ref p, mut ref n, e, ref f, ref args); }
    if (f == "toInt" || f == "toLong" || f == "toDouble" || f == "toByte") {
        return nativeConvert(ref p, mut ref n, e, args[0]);
    }
    if (f == "copy") {
        if (!isStored(ref p, args[0])) { return nativeValue(ref p, mut ref n, args[0]); }
        Spot from = nativePlace(ref p, mut ref n, args[0]);
        int value = copyValue(ref p, mut ref n, ref from, type);
        return fresh2(ref p, mut ref n, value, type);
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
    int result = callRuntime(ref p, mut ref n, ref name, ref values, type);
    return fresh2(ref p, mut ref n, result, type);
}

int nativeCall(ref Tree p, mut ref Native n, int e) {
    int f = calledFunction(ref p, ref n.c, e);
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
        } else if (isCopied(n.c.types.written[p.decls[f].params[k].type])) {
            if (k >= last_call) {
                add(mut ref values, nativeDirect(ref p, mut ref n, value));
            } else {
                add(mut ref values, nativeValue(ref p, mut ref n, value));
            }
        } else {                            // the function gets the address, and owns what is there
            int given = nativeValue(ref p, mut ref n, value);
            add(mut ref taken, given);
            add(mut ref values, addressOf(mut ref n, inCell(given)));
        }
    }
    for (int cell : taken) { nativeTaken(mut ref n, cell); }
    int unit = unitFor(mut ref n, "function", f, 0);
    int type = nativeType(ref n, e);
    int result = callUnit(ref p, mut ref n, unit, ref values, type);
    return fresh2(ref p, mut ref n, result, type);
}

// ---- Other expressions ----

void leaveNative(ref Tree p, mut ref Native n) {
    nativeDropFrom(ref p, mut ref n, n.body);
    jump(mut ref n, n.leave);
}

int nativeTry(ref Tree p, mut ref Native n, int e) {
    int left = p.exprs[e].left;
    int value = nativeValue(ref p, mut ref n, left);
    int from = nativeType(ref n, left);
    int to = n.c.types.written[p.decls[n.current].result];
    int good = newLabel(mut ref n);
    int tag = loadPart(mut ref n, inCell(value), 0, 4);
    op(mut ref n, Op.JumpUnless, -1, tag, -1, good);
    int message = takeCase(ref p, mut ref n, from, 1, inCell(value));
    Spot result = copy(ref n.result);
    makeInto(ref p, mut ref n, ref result, to, 1, [message]);
    leaveNative(ref p, mut ref n);
    label(mut ref n, good);
    if (nativeType(ref n, e) == 6) { return -1; }
    int out = takeCase(ref p, mut ref n, from, 0, inCell(value));
    return fresh2(ref p, mut ref n, out, nativeType(ref n, e));
}

int nativeStored(ref Tree p, mut ref Native n, int e) {
    int type = nativeType(ref n, e);
    Spot from = nativePlace(ref p, mut ref n, e);
    int value = load(ref p, mut ref n, ref from, type);
    if (nativeHolds(ref p, mut ref n, type)) { zero(ref p, mut ref n, ref from, type); }
    return fresh2(ref p, mut ref n, value, type);
}

List<int> nativeItems(ref Tree p, mut ref Native n, int e) {
    mut List<int> values = [];
    for (ref Item i : p.exprs[e].items) { add(mut ref values, nativeValue(ref p, mut ref n, i.value)); }
    for (int value : values) { nativeTaken(mut ref n, value); }
    return values;
}

int nativeStruct(ref Tree p, mut ref Native n, int e) {
    int type = nativeType(ref n, e);
    List<int> values = nativeItems(ref p, mut ref n, e);
    int block = cellFor(ref p, mut ref n, type);
    if (values.length == 0) {
        zero(ref p, mut ref n, inCell(block), type);
        return fresh2(ref p, mut ref n, block, type);
    }
    List<int> types = fieldTypes(ref p, ref n, type);
    for (int i = 0; i < values.length; i++) {
        for (int k = 0; k < types.length; k++) {
            if (p.decls[n.c.types.rows[type].decl].params[k].name == p.exprs[e].items[i].name) {
                Spot to = moved(inCell(block), spaceOf(ref p, ref n, ref types, k, types[k]));
                store(ref p, mut ref n, ref to, types[k], values[i]);
            }
        }
    }
    return fresh2(ref p, mut ref n, block, type);
}

int nativeList(ref Tree p, mut ref Native n, int e) {
    int type = nativeType(ref n, e);
    int item = nativeInner(ref n, type);
    int size = sizeOf(ref p, ref n, item);
    List<int> values = nativeItems(ref p, mut ref n, e);
    int list = cellFor(ref p, mut ref n, type);
    if (values.length == 0) {
        zero(ref p, mut ref n, inCell(list), type);
        return fresh2(ref p, mut ref n, list, type);
    }
    int to = addressOf(mut ref n, inCell(list));
    int count = constant(mut ref n, values.length);
    int fixed = constant(mut ref n, size);
    callRuntime(ref p, mut ref n, "$sizeList", [to, count, fixed], 6);
    int start = loadPart(mut ref n, inCell(list), 0, 8);
    for (int i = 0; i < values.length; i++) {
        store(ref p, mut ref n, behind(start, i * size), item, values[i]);
    }
    return fresh2(ref p, mut ref n, list, type);
}

int nativeUnary(ref Tree p, mut ref Native n, int e) {
    int type = nativeType(ref n, e);
    int x = nativeValue(ref p, mut ref n, p.exprs[e].left);
    int t = newTemp(mut ref n);
    atLine(ref p, mut ref n, e);
    if (p.exprs[e].op == "!") {
        op(mut ref n, Op.Not, t, x, -1, 0);
    } else if (type == 3) {
        op(mut ref n, Op.RealNegate, t, x, -1, 0);
    } else {
        int fixed = constant(mut ref n, 0);
        op(mut ref n, Op.Subtract, t, fixed, x, widthOf(type));
    }
    return t;
}

int nativeLiteral(ref Tree p, mut ref Native n, int e) {
    int type = nativeType(ref n, e);
    if (type == 7) {
        int address = textAddress(mut ref n, ref p.exprs[e].text);
        return load(ref p, mut ref n, behind(address, 0), 7);
    }
    if (type == 5) {
        if (p.exprs[e].text == "true") { return constant(mut ref n, 1); }
        return constant(mut ref n, 0);
    }
    switch (parseDouble(withoutMarks(ref p.exprs[e].text))) {
        case Ok(x) -> { return constant(mut ref n, realBits(x)); }
        case Fail(message) -> { stop("the checker accepted this number"); }
    }
}

int wholeConstant(mut ref Native n, ref String digits, int type) {
    if (type == 3) {
        switch (parseDouble(ref digits)) {
            case Ok(x) -> {
                if (x < 0) { return constant(mut ref n, realBits(-x) - 9223372036854775807 - 1); }
                return constant(mut ref n, realBits(x));
            }
            case Fail(message) -> { stop("the checker accepted this number"); }
        }
    }
    switch (parseLong(ref digits)) {
        case Ok(x) -> { return constant(mut ref n, x); }
        case Fail(message) -> { stop("the checker accepted this number"); }
    }
}

int nativePlain(ref Tree p, mut ref Native n, int e) {
    int type = nativeType(ref n, e);
    switch (wholeLiteral(ref p, e)) {
        case Some(digits) -> { return wholeConstant(mut ref n, ref digits, type); }
        case None -> { }
    }
    switch (ref p.exprs[e].kind) {
        case "literal" -> { return nativeLiteral(ref p, mut ref n, e); }
        case "call" -> { return nativeCall(ref p, mut ref n, e); }
        case "struct" -> { return nativeStruct(ref p, mut ref n, e); }
        case "case" -> {
            int which = findCase(ref p, ref n.c.types, type, ref p.exprs[e].text);
            List<int> values = nativeItems(ref p, mut ref n, e);
            int made = makeCase(ref p, mut ref n, type, which, ref values);
            return fresh2(ref p, mut ref n, made, type);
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
int nativeValue(ref Tree p, mut ref Native n, int e) {
    int value = nativePlain(ref p, mut ref n, e);
    if (n.c.expr_to[e] != 3 || nativeType(ref n, e) == 3) { return value; }
    int t = newTemp(mut ref n);
    op(mut ref n, Op.ToReal, t, value, -1, 0);
    return t;
}

// ---- Statements ----
// The frame shrinks again after each statement and block, so that their cells share the same memory.

void nativeBindings(ref Tree p, mut ref Native n, ref List<Name> names, int type, int which, ref Spot base,
                    boolean lent) {
    for (int k = 0; k < names.length; k++) {
        int value = caseValue(ref p, ref n.c.types, type, which, k);
        Spot from = caseSpot(ref p, mut ref n, type, which, k, ref base);
        if (lent) {
            addNativeVar(mut ref n, ref names[k].text, value, ref from);
        } else {
            int cell = cellFor(ref p, mut ref n, value);
            if (isCopied(value)) {
                int loaded = load(ref p, mut ref n, ref from, value);
                set(mut ref n, cell, loaded);
            } else {
                opMemory(mut ref n, Op.Copy, -1, -1, sizeOf(ref p, ref n, value), inCell(cell), ref from);
            }
            if (nativeHolds(ref p, mut ref n, value)) {
                zero(ref p, mut ref n, ref from, value);
                nativeOwn(ref p, mut ref n, inCell(cell), value);
            }
            addNativeVar(mut ref n, ref names[k].text, value, inCell(cell));
        }
    }
}

void nativeSwitch(ref Tree p, mut ref Native n, ref Stmt s) {
    int e = s.value;
    int type = nativeType(ref n, e);
    int left = p.exprs[e].left;
    boolean lent = s.mark != "";
    boolean on_map = lent && p.exprs[e].kind == "index"
        && kindOf(ref n.c.types, nativeType(ref n, left)) == "Map";
    mut Spot spot = noSpot();
    mut int value = -1;                     // a number, or the tag of an enum
    if (on_map) {
        int map = nativeType(ref n, left);
        int address = nativeRef(ref p, mut ref n, left);
        int key = nativeKey(ref p, mut ref n, p.exprs[e].right, map);
        int text = isTextMap(mut ref n, map);
        int size = constant(mut ref n, sizeOf(ref p, ref n, n.c.types.rows[map].b));
        value = callRuntime(ref p, mut ref n, "$mapFind", [address, key, text, size], 2);
        spot = behind(value, 0);
    } else if (isCopied(type)) {
        value = nativeValue(ref p, mut ref n, e);
    } else if (lent) {
        spot = nativePlace(ref p, mut ref n, e);
        if (type != 7) { value = loadPart(mut ref n, ref spot, 0, 4); }
    } else {
        spot = inCell(nativeValue(ref p, mut ref n, e));
        if (type != 7) { value = loadPart(mut ref n, ref spot, 0, 4); }
    }
    int vars = n.vars.length;
    int owned = n.owned.length;
    int done = newLabel(mut ref n);
    for (ref Arm a : s.arms) {
        int next = newLabel(mut ref n);
        int frame = n.frame;
        if (on_map) {
            if (a.text == "None") {
                op(mut ref n, Op.JumpIf, -1, value, -1, next);
            } else {
                op(mut ref n, Op.JumpUnless, -1, value, -1, next);
                if (a.names.length > 0) {
                    int item = caseValue(ref p, ref n.c.types, type, 1, 0);
                    addNativeVar(mut ref n, ref a.names[0].text, item, ref spot);
                }
            }
        } else if (a.kind == "case") {
            int which = findCase(ref p, ref n.c.types, type, ref a.text);
            int fixed = constant(mut ref n, which);
            op(mut ref n, Op.JumpCompare, 1, value, fixed, next);
            nativeBindings(ref p, mut ref n, ref a.names, type, which, ref spot, lent);
        } else if (a.kind != "default" && type == 7) {
            int x = addressOf(mut ref n, ref spot);
            int y = textAddress(mut ref n, ref a.text);
            int same = callRuntime(ref p, mut ref n, "$equal", [x, y], 5);
            op(mut ref n, Op.JumpUnless, -1, same, -1, next);
        } else if (a.kind != "default" && type == 5) {
            if (a.text == "true") {
                int fixed = constant(mut ref n, 1);
                op(mut ref n, Op.JumpCompare, 1, value, fixed, next);
            } else {
                int fixed = constant(mut ref n, 0);
                op(mut ref n, Op.JumpCompare, 1, value, fixed, next);
            }
        } else if (a.kind != "default") {
            mut String digits = withoutMarks(ref a.text);
            if (a.negative) { digits = "-" + digits; }
            int wanted = wholeConstant(mut ref n, ref digits, type);
            op(mut ref n, Op.JumpCompare, 1, value, wanted, next);
        }
        nativeBlock(ref p, mut ref n, ref a.body);
        nativeRelease(ref p, mut ref n, owned);
        while (n.vars.length > vars) { removeLast(mut ref n.vars); }
        jump(mut ref n, done);
        label(mut ref n, next);
        n.frame = frame;
    }
    label(mut ref n, done);
}

void nativeLoopBody(ref Tree p, mut ref Native n, ref List<Stmt> body, int loop, int again, int after) {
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
void nativeWhile(ref Tree p, mut ref Native n, ref Stmt s) {
    int body = newLabel(mut ref n);
    int again = newLabel(mut ref n);
    int after = newLabel(mut ref n);
    jump(mut ref n, again);
    n.depth += 1;
    label(mut ref n, body);
    nativeLoopBody(ref p, mut ref n, ref s.body, n.owned.length, again, after);
    label(mut ref n, again);
    nativeJump(ref p, mut ref n, s.value, true, body);
    n.depth -= 1;
    label(mut ref n, after);
}

void nativeCount(ref Tree p, mut ref Native n, ref Stmt s) {
    int type = n.c.types.written[s.type];
    int vars = n.vars.length;
    int counter = cellFor(ref p, mut ref n, type);
    int owned = n.owned.length;
    int start = nativeValue(ref p, mut ref n, s.value);
    set(mut ref n, counter, start);
    nativeRelease(ref p, mut ref n, owned);
    addNativeVar(mut ref n, ref s.name, type, inCell(counter));
    int body = newLabel(mut ref n);
    int again = newLabel(mut ref n);
    int test = newLabel(mut ref n);
    int after = newLabel(mut ref n);
    jump(mut ref n, test);
    n.depth += 1;
    label(mut ref n, body);
    nativeLoopBody(ref p, mut ref n, ref s.body, owned, again, after);
    label(mut ref n, again);
    mut int step = constant(mut ref n, 1);
    if (s.step >= 0) { step = nativeDirect(ref p, mut ref n, s.step); }
    if (!n.quiet) { n.line = lineOf(s.at); }
    arithmetic(mut ref n, ref s.op, counter, counter, step, type);
    nativeRelease(ref p, mut ref n, owned);
    label(mut ref n, test);
    nativeJump(ref p, mut ref n, s.condition, true, body);
    n.depth -= 1;
    label(mut ref n, after);
    while (n.vars.length > vars) { removeLast(mut ref n.vars); }
}

void nativeEach(ref Tree p, mut ref Native n, ref Stmt s) {
    int item = n.c.types.written[s.type];
    int vars = n.vars.length;
    int owned = n.owned.length;
    mut Spot list = noSpot();
    if (s.mark != "" || isCopied(item)) {
        list = nativePlace(ref p, mut ref n, s.value);
    } else {                                // a value of its own, which nothing else changes
        list = inCell(nativeValue(ref p, mut ref n, s.value));
    }
    int i = newCell(mut ref n, 8, 8, false);
    int fixed = constant(mut ref n, 0);
    op(mut ref n, Op.Set, i, fixed, -1, 0);
    int body = newLabel(mut ref n);
    int again = newLabel(mut ref n);
    int test = newLabel(mut ref n);
    int after = newLabel(mut ref n);
    jump(mut ref n, test);
    n.depth += 1;
    label(mut ref n, body);
    int loop = n.owned.length;
    int start = loadPart(mut ref n, ref list, 0, 8);
    int address = newTemp(mut ref n);
    op(mut ref n, Op.Item, address, i, start, sizeOf(ref p, ref n, item));
    Spot from = behind(address, 0);
    if (s.mark != "") {
        addNativeVar(mut ref n, ref s.name, item, ref from);
    } else {
        int cell = cellFor(ref p, mut ref n, item);
        if (isCopied(item)) {
            int loaded = load(ref p, mut ref n, ref from, item);
            set(mut ref n, cell, loaded);
        } else {
            opMemory(mut ref n, Op.Copy, -1, -1, sizeOf(ref p, ref n, item), inCell(cell), ref from);
        }
        if (nativeHolds(ref p, mut ref n, item)) {
            zero(ref p, mut ref n, ref from, item);
            nativeOwn(ref p, mut ref n, inCell(cell), item);
        }
        addNativeVar(mut ref n, ref s.name, item, inCell(cell));
    }
    nativeLoopBody(ref p, mut ref n, ref s.body, loop, again, after);
    nativeRelease(ref p, mut ref n, loop);
    label(mut ref n, again);
    int count_one = constant(mut ref n, 1);
    op(mut ref n, Op.Add, i, i, count_one, 8);
    label(mut ref n, test);
    int length = loadPart(mut ref n, ref list, 8, 4);
    op(mut ref n, Op.JumpCompare, 2, i, length, body);
    n.depth -= 1;
    label(mut ref n, after);
    while (n.vars.length > vars) { removeLast(mut ref n.vars); }
    nativeRelease(ref p, mut ref n, owned);
}

void nativeDeclare(ref Tree p, mut ref Native n, ref Stmt s) {
    int owned = n.owned.length;
    int type = n.c.types.written[s.type];
    int cell = cellFor(ref p, mut ref n, type);
    int frame = n.frame;
    int value = nativeValue(ref p, mut ref n, s.value);
    store(ref p, mut ref n, inCell(cell), type, value);
    nativeTaken(mut ref n, value);
    nativeRelease(ref p, mut ref n, owned);
    n.frame = frame;
    nativeOwn(ref p, mut ref n, inCell(cell), type);
    addNativeVar(mut ref n, ref s.name, type, inCell(cell));
}

void nativeAssign(ref Tree p, mut ref Native n, ref Stmt s) {
    Spot to = nativePlace(ref p, mut ref n, s.target);
    int type = nativeType(ref n, s.target);
    if (s.op == "=") {
        int value = nativeValue(ref p, mut ref n, s.value);
        if (nativeHolds(ref p, mut ref n, type)) { dropSpot(ref p, mut ref n, ref to, type); }
        store(ref p, mut ref n, ref to, type, value);
        nativeTaken(mut ref n, value);
        return;
    }
    if (type == 7) {
        int more = nativeRef(ref p, mut ref n, s.value);
        int address = addressOf(mut ref n, ref to);
        callRuntime(ref p, mut ref n, "$append", [address, more], 6);
        return;
    }
    int value = nativeDirect(ref p, mut ref n, s.value);
    if (!n.quiet) { n.line = lineOf(s.at); }
    if (!to.pointer && n.cells[to.cell].width > 0) {
        arithmetic(mut ref n, ref s.op, to.cell, to.cell, value, type);
        return;
    }
    int old = load(ref p, mut ref n, ref to, type);
    int t = newTemp(mut ref n);
    arithmetic(mut ref n, ref s.op, t, old, value, type);
    store(ref p, mut ref n, ref to, type, t);
}

void nativeIf(ref Tree p, mut ref Native n, ref Stmt s) {
    int done = newLabel(mut ref n);
    for (ref Arm a : s.arms) {
        int next = newLabel(mut ref n);
        int frame = n.frame;
        if (a.kind == "if") { nativeJump(ref p, mut ref n, a.condition, false, next); }
        n.frame = frame;
        nativeBlock(ref p, mut ref n, ref a.body);
        if (a.kind == "if") { jump(mut ref n, done); }
        label(mut ref n, next);
    }
    label(mut ref n, done);
}

void nativeStatement(ref Tree p, mut ref Native n, ref Stmt s) {
    if (s.kind == "declare") {
        nativeDeclare(ref p, mut ref n, ref s);
        return;
    }
    int owned = n.owned.length;
    int frame = n.frame;
    switch (ref s.kind) {
        case "assign" -> { nativeAssign(ref p, mut ref n, ref s); }
        case "expr" -> { nativeValue(ref p, mut ref n, s.value); }
        case "if" -> { nativeIf(ref p, mut ref n, ref s); }
        case "while" -> { nativeWhile(ref p, mut ref n, ref s); }
        case "count" -> { nativeCount(ref p, mut ref n, ref s); }
        case "each" -> { nativeEach(ref p, mut ref n, ref s); }
        case "switch" -> { nativeSwitch(ref p, mut ref n, ref s); }
        case "break" -> {
            nativeDropFrom(ref p, mut ref n, n.loop);
            jump(mut ref n, n.after);
        }
        case "continue" -> {
            nativeDropFrom(ref p, mut ref n, n.loop);
            jump(mut ref n, n.again);
        }
        default -> {
            if (s.value >= 0) {
                int value = nativeValue(ref p, mut ref n, s.value);
                Spot result = copy(ref n.result);
                store(ref p, mut ref n, ref result, nativeType(ref n, s.value), value);
                nativeTaken(mut ref n, value);
            }
            leaveNative(ref p, mut ref n);
            while (n.owned.length > owned) { removeLast(mut ref n.owned); }
        }
    }
    nativeRelease(ref p, mut ref n, owned);
    n.frame = frame;
}

void nativeBlock(ref Tree p, mut ref Native n, ref List<Stmt> block) {
    int vars = n.vars.length;
    int owned = n.owned.length;
    int frame = n.frame;
    for (ref Stmt s : block) { nativeStatement(ref p, mut ref n, ref s); }
    nativeRelease(ref p, mut ref n, owned);
    while (n.vars.length > vars) { removeLast(mut ref n.vars); }
    n.frame = frame;
}

// ---- Units ----

void nativeContract(ref Tree p, mut ref Native n, ref Contract k) {
    int vars = n.vars.length;
    int frame = n.frame;
    int result = n.c.types.written[p.decls[n.current].result];
    int done = newLabel(mut ref n);
    Spot spot = copy(ref n.result);
    if (k.ensures_ && result != 6) { addNativeVar(mut ref n, "result", result, ref spot); }
    if (k.only_case != "") {
        int which = findCase(ref p, ref n.c.types, result, ref k.only_case);
        int tag = loadPart(mut ref n, ref spot, 0, 4);
        int fixed = constant(mut ref n, which);
        op(mut ref n, Op.JumpCompare, 1, tag, fixed, done);
        nativeBindings(ref p, mut ref n, ref k.names, result, which, ref spot, true);
    }
    nativeJump(ref p, mut ref n, k.value, true, done);
    int line = constant(mut ref n, lineOf(k.at));
    if (k.ensures_) {
        callRuntime(ref p, mut ref n, "$brokenEnsures", [line], 6);
    } else {
        callRuntime(ref p, mut ref n, "$brokenRequires", [line], 6);
    }
    label(mut ref n, done);
    while (n.vars.length > vars) { removeLast(mut ref n.vars); }
    n.frame = frame;
}

// Parameter `k` lies above the frame, where the caller put it.
int parameter(mut ref Native n, int k, int width) {
    add(mut ref n.cells, Cell { width: width, size: 8, offset: 16 + 8 * k, addressed: false, temporary: false });
    return n.cells.length - 1;
}

void nativeFunction(ref Tree p, mut ref Native n, int f) {
    n.current = f;
    n.quiet = slice(ref p.decls[f].name, 0, 1) == "$";
    if (!n.quiet) { n.line = lineOf(p.decls[f].at); }
    int type = n.c.types.written[p.decls[f].result];
    mut int first = 0;
    if (isCopied(type)) {
        int cell = cellFor(ref p, mut ref n, type);
        n.result = inCell(cell);
        int fixed = constant(mut ref n, 0);
        op(mut ref n, Op.Set, cell, fixed, -1, 0);
    } else if (type != 6) {
        first = 1;
        n.result = behind(parameter(mut ref n, 0, 8), 0);
        Spot result = copy(ref n.result);
        zero(ref p, mut ref n, ref result, type);
    }
    for (int k = 0; k < p.decls[f].params.length; k++) {
        String mark = copy(ref p.decls[f].params[k].mark);
        boolean lent = mark == "ref" || mark == "mut ref";
        int given = n.c.types.written[p.decls[f].params[k].type];
        mut Spot spot = noSpot();
        if (isCopied(given) && !lent) {
            spot = inCell(parameter(mut ref n, first + k, widthOf(given)));
        } else {
            spot = behind(parameter(mut ref n, first + k, 8), 0);
            if (!lent) { nativeOwn(ref p, mut ref n, ref spot, given); }
        }
        addNativeVar(mut ref n, ref p.decls[f].params[k].name, given, ref spot);
    }
    n.body = n.owned.length;
    for (ref Contract k : p.decls[f].contracts) {
        if (!k.ensures_) { nativeContract(ref p, mut ref n, ref k); }
    }
    n.leave = newLabel(mut ref n);
    nativeBlock(ref p, mut ref n, ref p.decls[f].body);
    label(mut ref n, n.leave);
    for (ref Contract k : p.decls[f].contracts) {
        if (k.ensures_) { nativeContract(ref p, mut ref n, ref k); }
    }
    nativeRelease(ref p, mut ref n, 0);
    if (isCopied(type)) {
        op(mut ref n, Op.Return, -1, n.result.cell, -1, 0);
    } else {
        op(mut ref n, Op.Return, -1, -1, -1, 0);
    }
}

// Frees everything that a value owns. The argument is its address.
void nativeDropType(ref Tree p, mut ref Native n, int type) {
    int x = parameter(mut ref n, 0, 8);
    Spot value = behind(x, 0);
    String kind = kindOf(ref n.c.types, type);
    if (kind == "List" || kind == "Map") {
        mut int inside_type = n.c.types.rows[type].a;
        if (kind == "Map") { inside_type = n.c.types.rows[type].b; }
        int size = constant(mut ref n, sizeOf(ref p, ref n, inside_type));
        int drop = dropAddress(ref p, mut ref n, inside_type);
        if (kind == "List") {
            callRuntime(ref p, mut ref n, "$dropList", [x, size, drop], 6);
        } else {
            int text = isTextMap(mut ref n, type);
            callRuntime(ref p, mut ref n, "$dropMap", [x, text, size, drop], 6);
        }
    }
    if (kind == "struct") {
        List<int> types = fieldTypes(ref p, ref n, type);
        dropFields(ref p, mut ref n, ref types, ref value);
    }
    for (int i = 0; i < caseCount(ref p, ref n.c.types, type); i++) {
        List<int> types = caseTypes(ref p, ref n, type, i);
        if (types.length == 0) { continue; }
        int next = newLabel(mut ref n);
        int tag = loadPart(mut ref n, ref value, 0, 4);
        int fixed = constant(mut ref n, i);
        op(mut ref n, Op.JumpCompare, 1, tag, fixed, next);
        if (nativeBoxed(ref p, mut ref n, type)) {
            int block = loadPart(mut ref n, ref value, 8, 8);
            int size = constant(mut ref n, blockSize(ref p, ref n, type, i));
            int unit = unitFor(mut ref n, "block", type, i);
            int drop = unitAddress(mut ref n, unit);
            int single = constant(mut ref n, 1);
            callRuntime(ref p, mut ref n, "$dropBlock", [block, single, size, size, drop], 6);
        } else {
            dropFields(ref p, mut ref n, ref types, moved(ref value, 8));
        }
        label(mut ref n, next);
    }
}

void dropFields(ref Tree p, mut ref Native n, ref List<int> types, ref Spot base) {
    for (int k = 0; k < types.length; k++) {
        if (nativeHolds(ref p, mut ref n, types[k])) {
            Spot field = moved(ref base, spaceOf(ref p, ref n, ref types, k, types[k]));
            dropSpot(ref p, mut ref n, ref field, types[k]);
        }
    }
}

void copyFields(ref Tree p, mut ref Native n, ref List<int> types, ref Spot to, ref Spot from) {
    for (int k = 0; k < types.length; k++) {
        int offset = spaceOf(ref p, ref n, ref types, k, types[k]);
        copyInto(ref p, mut ref n, moved(ref to, offset), moved(ref from, offset), types[k]);
    }
}

// Makes a separate copy of a value. The arguments are the addresses of the copy and of the value.
void nativeCopyType(ref Tree p, mut ref Native n, int type) {
    int to_cell = parameter(mut ref n, 0, 8);
    int from_cell = parameter(mut ref n, 1, 8);
    Spot to = behind(to_cell, 0);
    Spot from = behind(from_cell, 0);
    String kind = kindOf(ref n.c.types, type);
    if (kind == "List" || kind == "Map") {
        mut int inside_type = n.c.types.rows[type].a;
        if (kind == "Map") { inside_type = n.c.types.rows[type].b; }
        int size = constant(mut ref n, sizeOf(ref p, ref n, inside_type));
        int each = copyAddress(ref p, mut ref n, inside_type);
        if (kind == "List") {
            callRuntime(ref p, mut ref n, "$copyList", [to_cell, from_cell, size, each], 6);
        } else {
            int text = isTextMap(mut ref n, type);
            callRuntime(ref p, mut ref n, "$copyMap", [to_cell, from_cell, text, size, each], 6);
        }
    }
    if (kind == "struct") {
        List<int> types = fieldTypes(ref p, ref n, type);
        copyFields(ref p, mut ref n, ref types, ref to, ref from);
    }
    int cases = caseCount(ref p, ref n.c.types, type);
    if (cases == 0) { return; }
    zero(ref p, mut ref n, ref to, type);
    int which = loadPart(mut ref n, ref from, 0, 4);
    storePart(mut ref n, ref to, 0, 4, which);
    for (int i = 0; i < cases; i++) {
        List<int> types = caseTypes(ref p, ref n, type, i);
        if (types.length == 0) { continue; }
        int next = newLabel(mut ref n);
        int tag = loadPart(mut ref n, ref from, 0, 4);
        int fixed = constant(mut ref n, i);
        op(mut ref n, Op.JumpCompare, 1, tag, fixed, next);
        if (nativeBoxed(ref p, mut ref n, type)) {
            int size = constant(mut ref n, blockSize(ref p, ref n, type, i));
            int mine = callRuntime(ref p, mut ref n, "$allocate", [size], 2);
            storePart(mut ref n, ref to, 8, 8, mine);
            int block = loadPart(mut ref n, ref from, 8, 8);
            copyFields(ref p, mut ref n, ref types, behind(mine, 0), behind(block, 0));
        } else {
            copyFields(ref p, mut ref n, ref types, moved(ref to, 8), moved(ref from, 8));
        }
        label(mut ref n, next);
    }
}

// The first unit: runs `main` and then ends the program.
void nativeStart(ref Tree p, mut ref Native n) {
    int main = orStop(get(ref n.c.functions, "main"), "the checker found `main`");
    int type = n.c.types.written[p.decls[main].result];
    int unit = unitFor(mut ref n, "function", main, 0);
    int result = callUnit(ref p, mut ref n, unit, [], type);
    if (type != 6) {
        int good = newLabel(mut ref n);
        int tag = loadPart(mut ref n, inCell(result), 0, 4);
        op(mut ref n, Op.JumpUnless, -1, tag, -1, good);
        Spot place = caseSpot(ref p, mut ref n, type, 1, 0, inCell(result));
        int message = addressOf(mut ref n, ref place);
        callRuntime(ref p, mut ref n, "$failed", [message], 6);
        label(mut ref n, good);
    }
    callRuntime(ref p, mut ref n, "$finish", [], 6);
    op(mut ref n, Op.Return, -1, -1, -1, 0);
}

void nativeUnit(ref Tree p, mut ref Native n, int unit) {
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
    n.result = noSpot();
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
            List<int> types = caseTypes(ref p, ref n, id, which);
            Spot block = behind(parameter(mut ref n, 0, 8), 0);
            dropFields(ref p, mut ref n, ref types, ref block);
        }
        default -> { nativeStart(ref p, mut ref n); }
    }
    if (n.code.length == 0 || n.code[n.code.length - 1].op != Op.Return) {
        op(mut ref n, Op.Return, -1, -1, -1, 0);
    }
}

// ---- Native code, part 2: x86-64 ----
// Registers by number: 0 rax, 1 rcx, 2 rdx, 3 rbx, 4 rsp, 5 rbp, 6 rsi, 7 rdi, 8 to 15 r8 to r15.
// rax, rcx, rdx, rsi and rdi are free within one operation. rbx and r12 to r15 hold the cells of a function
// that are used most, and every function gives them back as they were.
//
// In the frame, from the top: the arguments, the return address, the old rbp, the cells, the saved registers,
// and room for the arguments of calls.

struct Fix { int at; int target; }          // 4 bytes that must become the distance to a label or a unit

struct Stub { int kind; int line; int at; int a; int b; }      // code that stops the program: kind 0 overflow,
                                            // 1 division by zero, 2 bad index, 3 too many calls
struct Code {
    boolean linux;
    List<byte> bytes;
    List<int> units;                        // where each unit starts, or -1
    List<Fix> unit_fixes;
    List<int> labels;
    List<Fix> label_fixes;
    List<Stub> stubs;
    Map<int, int> registers;                // for the offset of a cell in the frame
    List<int> saved;
    int saved_at;
}

long codeBase(boolean linux) {
    if (linux) { return 4194304; }
    return 4294967296;                      // macOS keeps the first 4 GB empty
}
long dataBase(boolean linux) { return codeBase(linux) + 536870912; }
long globalBase(boolean linux) { return codeBase(linux) + 805306368; }

void addNumber(mut ref List<byte> out, long value, int size) {
    mut long rest = value;
    for (int i = 0; i < size; i++) {
        mut long low = rest % 256;
        if (low < 0) { low += 256; }
        add(mut ref out, toByte(low));
        rest = (rest - low) / 256;
    }
}

void putNumber(mut ref List<byte> out, int at, long value) {
    mut List<byte> bytes = [];
    addNumber(mut ref bytes, value, 4);
    for (int i = 0; i < 4; i++) { out[at + i] = bytes[i]; }
}

void one(mut ref Code o, int b) { add(mut ref o.bytes, toByte(b)); }

void emitBytes(mut ref Code o, ref List<int> bytes) {
    for (int b : bytes) { one(mut ref o, b); }
}

// The start of an instruction. An `opcode` from 256 on has the byte 15 before it.
void start(mut ref Code o, int prefix, boolean wide, int opcode, int reg, int base) {
    if (prefix > 0) { one(mut ref o, prefix); }
    mut int rex = 64 + reg / 8 * 4 + base / 8;
    if (wide) { rex += 8; }
    one(mut ref o, rex);
    if (opcode >= 256) { one(mut ref o, 15); }
    one(mut ref o, opcode % 256);
}

// An instruction on a register and memory at `base` + `offset`.
void onMemory(mut ref Code o, int prefix, boolean wide, int opcode, int reg, int base, int offset) {
    start(mut ref o, prefix, wide, opcode, reg, base);
    mut int mode = 128;
    if (offset >= -128 && offset < 128) { mode = 64; }
    if (offset == 0 && base % 8 != 5) { mode = 0; }
    one(mut ref o, mode + reg % 8 * 8 + base % 8);
    if (base % 8 == 4) { one(mut ref o, 36); }
    if (mode == 64) { addNumber(mut ref o.bytes, offset, 1); }
    if (mode == 128) { addNumber(mut ref o.bytes, offset, 4); }
}

// An instruction on two registers. `reg` may also be part of the instruction.
void onRegister(mut ref Code o, int prefix, boolean wide, int opcode, int reg, int other) {
    start(mut ref o, prefix, wide, opcode, reg, other);
    one(mut ref o, 192 + reg % 8 * 8 + other % 8);
}

void number(mut ref Code o, int reg, long value) {
    if (value >= 0 && value < 4294967296) {
        if (reg >= 8) { one(mut ref o, 65); }
        one(mut ref o, 184 + reg % 8);
        addNumber(mut ref o.bytes, value, 4);
    } else if (value < 0 && value >= -2147483648) {
        onRegister(mut ref o, 0, true, 199, 0, reg);
        addNumber(mut ref o.bytes, value, 4);
    } else {
        one(mut ref o, 72 + reg / 8);
        one(mut ref o, 184 + reg % 8);
        addNumber(mut ref o.bytes, value, 8);
    }
}

// ---- Operands ----

long constantOf(ref Native n, int a) { return n.constants[-1 - a]; }
boolean isShort(ref Native n, int a) {
    return a < 0 && constantOf(ref n, a) >= -2147483648 && constantOf(ref n, a) <= 2147483647;
}

// The register that holds a cell, or -1.
int registerOf(ref Native n, ref Code o, int a) {
    if (a < 0 || n.cells[a].width == 0) { return -1; }
    return orElse(get(ref o.registers, n.cells[a].offset), -1);
}

void move(mut ref Code o, int to, int from) {
    if (to != from) { onRegister(mut ref o, 0, true, 139, to, from); }
}

void loadFrom(mut ref Code o, int reg, int base, int offset, long width) {
    if (width == 8) { onMemory(mut ref o, 0, true, 139, reg, base, offset); }
    else if (width == 4) { onMemory(mut ref o, 0, true, 99, reg, base, offset); }       // with its sign
    else { onMemory(mut ref o, 0, false, 256 + 182, reg, base, offset); }
}

void storeTo(mut ref Code o, int reg, int base, int offset, long width) {
    if (width == 8) { onMemory(mut ref o, 0, true, 137, reg, base, offset); }
    else if (width == 4) { onMemory(mut ref o, 0, false, 137, reg, base, offset); }
    else { onMemory(mut ref o, 0, false, 136, reg, base, offset); }
}

void fetch(ref Native n, mut ref Code o, int reg, int a) {
    if (a < 0) {
        number(mut ref o, reg, constantOf(ref n, a));
        return;
    }
    int holder = registerOf(ref n, ref o, a);
    if (holder >= 0) { move(mut ref o, reg, holder); } else { loadFrom(mut ref o, reg, 5, n.cells[a].offset, n.cells[a].width); }
}

void keep(ref Native n, mut ref Code o, int d, int reg) {
    int holder = registerOf(ref n, ref o, d);
    if (holder >= 0) { move(mut ref o, holder, reg); } else { storeTo(mut ref o, reg, 5, n.cells[d].offset, n.cells[d].width); }
}

// The register that already holds `a`, or `spare` after loading it there.
int inRegister(ref Native n, mut ref Code o, int a, int spare) {
    int holder = registerOf(ref n, ref o, a);
    if (holder >= 0) { return holder; }
    fetch(ref n, mut ref o, spare, a);
    return spare;
}

// Where to work out `d`: in its own register, unless `b` is still needed from there.
int workplace(ref Native n, ref Code o, int d, int b) {
    int holder = registerOf(ref n, ref o, d);
    if (holder < 0 || holder == registerOf(ref n, ref o, b)) { return 0; }
    return holder;
}

// `kind`: 0 add, 4 and, 5 subtract, 6 xor, 7 compare. Uses rcx if `b` has to be loaded.
void combine(ref Native n, mut ref Code o, int kind, boolean wide, int reg, int b) {
    if (isShort(ref n, b)) {
        long value = constantOf(ref n, b);
        if (value >= -128 && value < 128) {
            onRegister(mut ref o, 0, wide, 131, kind, reg);
            addNumber(mut ref o.bytes, value, 1);
        } else {
            onRegister(mut ref o, 0, wide, 129, kind, reg);
            addNumber(mut ref o.bytes, value, 4);
        }
        return;
    }
    if (b >= 0 && registerOf(ref n, ref o, b) < 0 && (n.cells[b].width == 8 || (n.cells[b].width == 4 && !wide))) {
        onMemory(mut ref o, 0, wide, kind * 8 + 3, reg, 5, n.cells[b].offset);
        return;
    }
    int other = inRegister(ref n, mut ref o, b, 1);
    onRegister(mut ref o, 0, wide, kind * 8 + 3, reg, other);
}

// The base register and offset of a place. Loads an address into `spare` if it must.
int baseOf(ref Native n, mut ref Code o, ref Spot s, int spare) {
    if (s.pointer) { return inRegister(ref n, mut ref o, s.cell, spare); }
    return 5;
}
int offsetOf(ref Native n, ref Spot s) {
    if (s.pointer) { return s.offset; }
    return n.cells[s.cell].offset + s.offset;
}

// ---- Jumps. Conditions by number: 0 overflow, 1 none, 2 below, 3 not below, 4 equal, 5 not equal, 6 not
// above, 7 above, 10 parity, 11 no parity, 12 less, 13 not less, 14 not greater, 15 greater ----

void jumpTo(mut ref Code o, int condition, int label) {     // condition -1 is always
    if (condition < 0) {
        one(mut ref o, 233);
    } else {
        one(mut ref o, 15);
        one(mut ref o, 128 + condition);
    }
    add(mut ref o.label_fixes, Fix { at: o.bytes.length, target: label });
    addNumber(mut ref o.bytes, 0, 4);
}

void stopIf(mut ref Code o, int condition, int kind, int line, int a, int b) {
    if (condition >= 0) { one(mut ref o, 15); }
    one(mut ref o, 128 + condition);
    for (ref Stub s : o.stubs) {
        if (s.kind == kind && s.line == line && kind != 2) {
            add(mut ref o.label_fixes, Fix { at: o.bytes.length, target: -1 - s.at });
            addNumber(mut ref o.bytes, 0, 4);
            return;
        }
    }
    int number = o.stubs.length;
    add(mut ref o.stubs, Stub { kind: kind, line: line, at: number, a: a, b: b });
    add(mut ref o.label_fixes, Fix { at: o.bytes.length, target: -1 - number });
    addNumber(mut ref o.bytes, 0, 4);
}

void callTo(mut ref Code o, int unit) {
    one(mut ref o, 232);
    add(mut ref o.unit_fixes, Fix { at: o.bytes.length, target: unit });
    addNumber(mut ref o.bytes, 0, 4);
}

int signedCondition(int how) {
    switch (how) {
        case 0 -> { return 4; }
        case 1 -> { return 5; }
        case 2 -> { return 12; }
        case 3 -> { return 14; }
        case 4 -> { return 15; }
        default -> { return 13; }
    }
}

void compareCells(ref Native n, mut ref Code o, int a, int b) {
    int reg = inRegister(ref n, mut ref o, a, 0);
    combine(ref n, mut ref o, 7, true, reg, b);
}

void keepCondition(ref Native n, mut ref Code o, int d, int condition) {
    onRegister(mut ref o, 0, false, 256 + 144 + condition, 0, 0);
    onRegister(mut ref o, 0, false, 256 + 182, 0, 0);
    keep(ref n, mut ref o, d, 0);
}

// ---- One operation at a time ----

void checkedMath(ref Native n, mut ref Code o, ref Ins i, int kind) {
    boolean wide = i.x == 8;
    int reg = workplace(ref n, ref o, i.d, i.b);
    fetch(ref n, mut ref o, reg, i.a);
    if (kind >= 0) {
        combine(ref n, mut ref o, kind, wide, reg, i.b);
    } else if (isShort(ref n, i.b)) {
        onRegister(mut ref o, 0, wide, 105, reg, reg);
        addNumber(mut ref o.bytes, constantOf(ref n, i.b), 4);
    } else {
        int other = inRegister(ref n, mut ref o, i.b, 1);
        onRegister(mut ref o, 0, wide, 256 + 175, reg, other);
    }
    if (i.x == 1) {
        onRegister(mut ref o, 0, false, 129, 7, reg);
        addNumber(mut ref o.bytes, 255, 4);
        stopIf(mut ref o, 7, 0, i.line, -1, -1);
    } else {
        stopIf(mut ref o, 0, 0, i.line, -1, -1);
    }
    if (i.x == 4 && (n.cells[i.d].width != 4 || registerOf(ref n, ref o, i.d) >= 0)) { onRegister(mut ref o, 0, true, 99, reg, reg); }
    keep(ref n, mut ref o, i.d, reg);
}

void divide(ref Native n, mut ref Code o, ref Ins i, boolean remainder) {
    boolean wide = i.x == 8;
    boolean known = isShort(ref n, i.b) && constantOf(ref n, i.b) != 0 && constantOf(ref n, i.b) != -1;
    fetch(ref n, mut ref o, 0, i.a);
    fetch(ref n, mut ref o, 1, i.b);
    mut int skip = 0;
    if (!known) {
        onRegister(mut ref o, 0, true, 133, 1, 1);
        stopIf(mut ref o, 4, 1, i.line, -1, -1);
        // The processor itself would stop at the least number divided by -1.
        onRegister(mut ref o, 0, true, 131, 7, 1);
        one(mut ref o, 255);
        one(mut ref o, 117);                                // over the next instructions if it is not -1
        if (remainder) {
            one(mut ref o, 7);
            onRegister(mut ref o, 0, false, 49, 2, 2);
            emitBytes(mut ref o, [102, 144]);               // does nothing, for 2 bytes
        } else {
            one(mut ref o, 11);
            onRegister(mut ref o, 0, wide, 247, 3, 0);
            stopIf(mut ref o, 0, 0, i.line, -1, -1);
        }
        one(mut ref o, 235);
        one(mut ref o, 0);
        skip = o.bytes.length;
    }
    if (wide) { one(mut ref o, 72); }
    one(mut ref o, 153);
    onRegister(mut ref o, 0, wide, 247, 7, 1);
    if (skip > 0) { o.bytes[skip - 1] = toByte(o.bytes.length - skip); }
    mut int reg = 0;
    if (remainder) { reg = 2; }
    if (!wide) { onRegister(mut ref o, 0, true, 99, reg, reg); }
    keep(ref n, mut ref o, i.d, reg);
}

// Loads a `double` into xmm register `x`.
void fetchReal(ref Native n, mut ref Code o, int x, int a) {
    if (a >= 0 && registerOf(ref n, ref o, a) < 0) {
        onMemory(mut ref o, 242, false, 256 + 16, x, 5, n.cells[a].offset);
    } else {
        int reg = inRegister(ref n, mut ref o, a, 0);
        onRegister(mut ref o, 102, true, 256 + 110, x, reg);
    }
}

void keepReal(ref Native n, mut ref Code o, int d) {
    int holder = registerOf(ref n, ref o, d);
    if (holder >= 0) {
        onRegister(mut ref o, 102, true, 256 + 126, 0, holder);
    } else {
        onMemory(mut ref o, 242, false, 256 + 17, 0, 5, n.cells[d].offset);
    }
}

void compareReal(ref Native n, mut ref Code o, ref Ins i) {
    fetchReal(ref n, mut ref o, 0, i.a);
    fetchReal(ref n, mut ref o, 1, i.b);
    // Comparing with NaN sets the same flags as `below`, so `less` is asked the other way round.
    boolean turned = i.x == 2 || i.x == 3;
    if (turned) { onRegister(mut ref o, 102, false, 256 + 46, 1, 0); } else { onRegister(mut ref o, 102, false, 256 + 46, 0, 1); }
    if (i.x == 2 || i.x == 4) {
        keepCondition(ref n, mut ref o, i.d, 7);
        return;
    }
    if (i.x == 3 || i.x == 5) {
        keepCondition(ref n, mut ref o, i.d, 3);
        return;
    }
    mut int parity = 11;
    mut int equal = 4;
    mut int both = 33;                      // and
    if (i.x == 1) {
        parity = 10;
        equal = 5;
        both = 9;                           // or
    }
    onRegister(mut ref o, 0, false, 256 + 144 + parity, 0, 0);
    onRegister(mut ref o, 0, false, 256 + 144 + equal, 0, 1);
    onRegister(mut ref o, 0, false, both, 1, 0);
    onRegister(mut ref o, 0, false, 256 + 182, 0, 0);
    keep(ref n, mut ref o, i.d, 0);
}

void toWhole(ref Native n, mut ref Code o, ref Ins i) {
    fetchReal(ref n, mut ref o, 0, i.a);
    onRegister(mut ref o, 242, true, 256 + 44, 0, 0);
    // The least `long` also means that the number did not fit, unless it was exactly that.
    onRegister(mut ref o, 0, true, 131, 7, 0);
    one(mut ref o, 1);
    emitBytes(mut ref o, [113, 24]);
    number(mut ref o, 1, -4332462841530417152);
    onRegister(mut ref o, 102, true, 256 + 126, 0, 2);
    onRegister(mut ref o, 0, true, 57, 1, 2);
    int before = o.bytes.length;
    stopIf(mut ref o, 5, 0, i.line, -1, -1);
    if (o.bytes.length - before + 18 != 24) { stop("the jump above is not as long as it should be"); }
    fits(ref n, mut ref o, ref i);
}

// Stops unless rax fits in the type of the result.
void fits(ref Native n, mut ref Code o, ref Ins i) {
    if (i.x == 4) {
        onRegister(mut ref o, 0, true, 99, 1, 0);
        onRegister(mut ref o, 0, true, 57, 0, 1);
        stopIf(mut ref o, 5, 0, i.line, -1, -1);
    }
    if (i.x == 1) {
        onRegister(mut ref o, 0, true, 129, 7, 0);
        addNumber(mut ref o.bytes, 255, 4);
        stopIf(mut ref o, 7, 0, i.line, -1, -1);
    }
    keep(ref n, mut ref o, i.d, 0);
}

void copyMemory(ref Native n, mut ref Code o, ref Ins i) {
    int from = baseOf(ref n, mut ref o, ref i.from, 1);
    int to = baseOf(ref n, mut ref o, ref i.to, 2);
    int from_offset = offsetOf(ref n, ref i.from);
    int to_offset = offsetOf(ref n, ref i.to);
    int size = toInt(i.x);
    if (size > 64) {
        onMemory(mut ref o, 0, true, 141, 6, from, from_offset);
        onMemory(mut ref o, 0, true, 141, 7, to, to_offset);
        number(mut ref o, 1, size);
        emitBytes(mut ref o, [243, 164]);
        return;
    }
    mut int k = 0;
    for (int width : [8, 4, 1]) {
        while (k + width <= size) {
            loadFrom(mut ref o, 0, from, from_offset + k, width);
            storeTo(mut ref o, 0, to, to_offset + k, width);
            k += width;
        }
    }
}

void zeroMemory(ref Native n, mut ref Code o, ref Ins i) {
    int to = baseOf(ref n, mut ref o, ref i.to, 2);
    int offset = offsetOf(ref n, ref i.to);
    int size = toInt(i.x);
    if (size > 64) {
        onMemory(mut ref o, 0, true, 141, 7, to, offset);
        number(mut ref o, 1, size);
        onRegister(mut ref o, 0, false, 49, 0, 0);
        emitBytes(mut ref o, [243, 170]);
        return;
    }
    onRegister(mut ref o, 0, false, 49, 0, 0);
    mut int k = 0;
    for (int width : [8, 4, 1]) {
        while (k + width <= size) {
            storeTo(mut ref o, 0, to, offset + k, width);
            k += width;
        }
    }
}

void passArguments(ref Native n, mut ref Code o, ref List<int> args) {
    for (int k = 0; k < args.length; k++) {
        if (isShort(ref n, args[k])) {
            onMemory(mut ref o, 0, true, 199, 0, 4, 8 * k);
            addNumber(mut ref o.bytes, constantOf(ref n, args[k]), 4);
        } else {
            int reg = inRegister(ref n, mut ref o, args[k], 0);
            storeTo(mut ref o, reg, 4, 8 * k, 8);
        }
    }
}

void systemCall(ref Native n, mut ref Code o, ref Ins i) {
    List<int> places = [0, 7, 6, 2, 10, 8, 9];
    for (int k = 0; k < i.args.length; k++) { fetch(ref n, mut ref o, places[k], i.args[k]); }
    if (!o.linux) {                         // macOS numbers them from 2^25, and reports errors in the carry flag
        onRegister(mut ref o, 0, true, 129, 0, 0);
        addNumber(mut ref o.bytes, 33554432, 4);
    }
    emitBytes(mut ref o, [15, 5]);
    if (!o.linux) {
        emitBytes(mut ref o, [115, 3]);
        onRegister(mut ref o, 0, true, 247, 3, 0);
    }
    keep(ref n, mut ref o, i.d, 0);
}

void wrapMath(ref Native n, mut ref Code o, ref Ins i) {
    fetch(ref n, mut ref o, 0, i.a);
    if (i.x == 0) {
        int other = inRegister(ref n, mut ref o, i.b, 1);
        onRegister(mut ref o, 0, true, 256 + 175, 0, other);
    }
    if (i.x == 1) { combine(ref n, mut ref o, 6, true, 0, i.b); }
    if (i.x == 2) { combine(ref n, mut ref o, 4, true, 0, i.b); }
    if (i.x == 3) {
        fetch(ref n, mut ref o, 1, i.b);
        onRegister(mut ref o, 0, true, 211, 5, 0);
    }
    keep(ref n, mut ref o, i.d, 0);
}

void itemAddress(ref Native n, mut ref Code o, ref Ins i) {
    int reg = workplace(ref n, ref o, i.d, i.b);
    fetch(ref n, mut ref o, reg, i.a);
    mut int shift = -1;
    for (int k = 0; k < 7; k++) {
        if (i.x == slicePower(k)) { shift = k; }
    }
    if (shift > 0) {
        onRegister(mut ref o, 0, true, 193, 4, reg);
        one(mut ref o, shift);
    } else if (shift < 0) {
        onRegister(mut ref o, 0, true, 105, reg, reg);
        addNumber(mut ref o.bytes, i.x, 4);
    }
    combine(ref n, mut ref o, 0, true, reg, i.b);
    keep(ref n, mut ref o, i.d, reg);
}

long slicePower(int k) {
    mut long power = 1;
    for (int i = 0; i < k; i++) { power *= 2; }
    return power;
}

void oneOperation(ref Native n, mut ref Code o, ref Ins i) {
    switch (ref i.op) {
        case Set -> {
            int holder = registerOf(ref n, ref o, i.d);
            if (holder >= 0) {
                fetch(ref n, mut ref o, holder, i.a);
            } else {
                int reg = inRegister(ref n, mut ref o, i.a, 0);
                keep(ref n, mut ref o, i.d, reg);
            }
        }
        case Load -> {
            int base = baseOf(ref n, mut ref o, ref i.from, 1);
            int reg = workplace(ref n, ref o, i.d, -1);
            loadFrom(mut ref o, reg, base, offsetOf(ref n, ref i.from), i.x);
            keep(ref n, mut ref o, i.d, reg);
        }
        case Store -> {
            int base = baseOf(ref n, mut ref o, ref i.to, 1);
            int reg = inRegister(ref n, mut ref o, i.a, 0);
            storeTo(mut ref o, reg, base, offsetOf(ref n, ref i.to), i.x);
        }
        case Copy -> { copyMemory(ref n, mut ref o, ref i); }
        case Zero -> { zeroMemory(ref n, mut ref o, ref i); }
        case Address -> {
            int base = baseOf(ref n, mut ref o, ref i.from, 1);
            int reg = workplace(ref n, ref o, i.d, -1);
            onMemory(mut ref o, 0, true, 141, reg, base, offsetOf(ref n, ref i.from));
            keep(ref n, mut ref o, i.d, reg);
        }
        case Global -> {
            int reg = workplace(ref n, ref o, i.d, -1);
            number(mut ref o, reg, globalBase(o.linux) + i.x * 8);
            keep(ref n, mut ref o, i.d, reg);
        }
        case Text -> {
            int reg = workplace(ref n, ref o, i.d, -1);
            number(mut ref o, reg, dataBase(o.linux) + i.x);
            keep(ref n, mut ref o, i.d, reg);
        }
        case UnitAddress -> {
            emitBytes(mut ref o, [72, 141, 5]);
            add(mut ref o.unit_fixes, Fix { at: o.bytes.length, target: toInt(i.x) });
            addNumber(mut ref o.bytes, 0, 4);
            keep(ref n, mut ref o, i.d, 0);
        }
        case Item -> { itemAddress(ref n, mut ref o, ref i); }
        case Bounds -> {
            compareCells(ref n, mut ref o, i.a, i.b);
            stopIf(mut ref o, 3, 2, i.line, i.a, i.b);
        }
        case Add -> { checkedMath(ref n, mut ref o, ref i, 0); }
        case Subtract -> { checkedMath(ref n, mut ref o, ref i, 5); }
        case Multiply -> { checkedMath(ref n, mut ref o, ref i, -1); }
        case Divide -> { divide(ref n, mut ref o, ref i, false); }
        case Remainder -> { divide(ref n, mut ref o, ref i, true); }
        case Wrap -> { wrapMath(ref n, mut ref o, ref i); }
        case Real -> {
            fetchReal(ref n, mut ref o, 0, i.a);
            fetchReal(ref n, mut ref o, 1, i.b);
            List<int> kinds = [88, 92, 89, 94];
            onRegister(mut ref o, 242, false, 256 + kinds[toInt(i.x)], 0, 1);
            keepReal(ref n, mut ref o, i.d);
        }
        case RealRemainder -> {
            fetch(ref n, mut ref o, 1, i.b);
            fetch(ref n, mut ref o, 0, i.a);
            one(mut ref o, 81);
            emitBytes(mut ref o, [221, 4, 36]);             // onto the stack of the old number unit
            onMemory(mut ref o, 0, true, 137, 0, 4, 0);
            emitBytes(mut ref o, [221, 4, 36]);
            emitBytes(mut ref o, [217, 248, 223, 224, 246, 196, 4, 117, 247]);      // until it is complete
            emitBytes(mut ref o, [221, 217, 221, 28, 36, 88]);
            keep(ref n, mut ref o, i.d, 0);
        }
        case RealNegate -> {
            fetch(ref n, mut ref o, 0, i.a);
            onRegister(mut ref o, 0, true, 256 + 186, 7, 0);
            one(mut ref o, 63);
            keep(ref n, mut ref o, i.d, 0);
        }
        case Compare -> {
            compareCells(ref n, mut ref o, i.a, i.b);
            keepCondition(ref n, mut ref o, i.d, signedCondition(toInt(i.x)));
        }
        case RealCompare -> { compareReal(ref n, mut ref o, ref i); }
        case Not -> {
            fetch(ref n, mut ref o, 0, i.a);
            onRegister(mut ref o, 0, false, 131, 6, 0);
            one(mut ref o, 1);
            keep(ref n, mut ref o, i.d, 0);
        }
        case ToReal -> {
            fetch(ref n, mut ref o, 0, i.a);
            onRegister(mut ref o, 242, true, 256 + 42, 0, 0);
            keepReal(ref n, mut ref o, i.d);
        }
        case ToWhole -> { toWhole(ref n, mut ref o, ref i); }
        case Fit -> {
            fetch(ref n, mut ref o, 0, i.a);
            fits(ref n, mut ref o, ref i);
        }
        case Label -> { o.labels[toInt(i.x)] = o.bytes.length; }
        case Jump -> { jumpTo(mut ref o, -1, toInt(i.x)); }
        case JumpIf -> {
            int reg = inRegister(ref n, mut ref o, i.a, 0);
            onRegister(mut ref o, 0, true, 133, reg, reg);
            jumpTo(mut ref o, 5, toInt(i.x));
        }
        case JumpUnless -> {
            int reg = inRegister(ref n, mut ref o, i.a, 0);
            onRegister(mut ref o, 0, true, 133, reg, reg);
            jumpTo(mut ref o, 4, toInt(i.x));
        }
        case JumpCompare -> {
            compareCells(ref n, mut ref o, i.a, i.b);
            jumpTo(mut ref o, signedCondition(i.d), toInt(i.x));
        }
        case Call -> {
            passArguments(ref n, mut ref o, ref i.args);
            callTo(mut ref o, toInt(i.x));
            if (i.d >= 0) { keep(ref n, mut ref o, i.d, 0); }
        }
        case CallAddress -> {
            passArguments(ref n, mut ref o, ref i.args);
            fetch(ref n, mut ref o, 0, i.a);
            onRegister(mut ref o, 0, false, 255, 2, 0);
        }
        case System -> { systemCall(ref n, mut ref o, ref i); }
        case CopyBytes -> {
            fetch(ref n, mut ref o, 7, i.d);
            fetch(ref n, mut ref o, 6, i.a);
            fetch(ref n, mut ref o, 1, i.b);
            emitBytes(mut ref o, [243, 164]);
        }
        case Fill -> {
            fetch(ref n, mut ref o, 7, i.d);
            fetch(ref n, mut ref o, 0, i.a);
            fetch(ref n, mut ref o, 1, i.b);
            emitBytes(mut ref o, [243, 170]);
        }
        case Return -> {
            if (i.a >= 0) { fetch(ref n, mut ref o, 0, i.a); }
            for (int k = 0; k < o.saved.length; k++) { loadFrom(mut ref o, o.saved[k], 5, o.saved_at - 8 * k, 8); }
            emitBytes(mut ref o, [201, 195]);
        }
    }
}

// ---- Whole functions ----

void weigh(mut ref Map<int, long> weights, ref Native n, int a, int depth) {
    if (a < 0 || n.cells[a].width == 0) { return; }
    mut long by = 1;
    for (int i = 0; i < depth && i < 5; i++) { by *= 8; }
    int offset = n.cells[a].offset;
    put(mut ref weights, offset, orElse(get(ref weights, offset), 0) + by);
}

// Gives a register to the cells that are used most. Cells at the same offset are never in use at the same
// time, so they share it.
void chooseRegisters(ref Native n, mut ref Code o) {
    mut Map<int, long> weights = Map {};
    for (ref Ins i : n.code) {
        if (i.op != Op.JumpCompare) { weigh(mut ref weights, ref n, i.d, i.depth); }
        weigh(mut ref weights, ref n, i.a, i.depth);
        weigh(mut ref weights, ref n, i.b, i.depth);
        if (i.to.pointer) { weigh(mut ref weights, ref n, i.to.cell, i.depth); }
        if (i.from.pointer) { weigh(mut ref weights, ref n, i.from.cell, i.depth); }
        for (int a : i.args) { weigh(mut ref weights, ref n, a, i.depth); }
    }
    for (ref Cell c : n.cells) {            // these have to stay in memory
        if (c.width == 0 || c.addressed) {
            for (int at = c.offset; at < c.offset + c.size; at += 8) { put(mut ref weights, at, 0); }
        }
    }
    for (int reg : [3, 12, 13, 14, 15]) {
        mut long most = 2;
        mut int best = 0;
        for (int offset : keys(ref weights)) {
            long weight = orElse(get(ref weights, offset), 0);
            if (weight > most) {
                most = weight;
                best = offset;
            }
        }
        if (most == 2) { return; }
        put(mut ref weights, best, 0);
        put(mut ref o.registers, best, reg);
        add(mut ref o.saved, reg);
    }
}

void assemble(ref Native n, mut ref Code o, int unit, int too_deep, ref List<int> stop_units) {
    o.labels = [];
    for (int i = 0; i <= n.labels; i++) { add(mut ref o.labels, -1); }
    o.label_fixes = [];
    o.stubs = [];
    o.registers = Map {};
    o.saved = [];
    chooseRegisters(ref n, mut ref o);
    mut int most_args = 0;
    for (ref Ins i : n.code) {
        if (i.args.length > most_args && i.op != Op.System) { most_args = i.args.length; }
    }
    o.saved_at = -n.most - 8;
    int size = roundUp(n.most + 8 * o.saved.length + 8 * most_args, 16);
    o.units[unit] = o.bytes.length;
    emitBytes(mut ref o, [85, 72, 137, 229]);
    if (!n.quiet) {
        onMemory(mut ref o, 0, true, 141, 0, 4, -size);
        number(mut ref o, 1, globalBase(o.linux));
        onMemory(mut ref o, 0, true, 59, 0, 1, 0);
        stopIf(mut ref o, 2, 3, too_deep, -1, -1);
    }
    if (size > 0) {
        onRegister(mut ref o, 0, true, 129, 5, 4);
        addNumber(mut ref o.bytes, size, 4);
    }
    for (int k = 0; k < o.saved.length; k++) { storeTo(mut ref o, o.saved[k], 5, o.saved_at - 8 * k, 8); }
    for (ref Cell c : n.cells) {
        if (c.offset > 0 && has(ref o.registers, c.offset)) {
            loadFrom(mut ref o, orElse(get(ref o.registers, c.offset), 0), 5, c.offset, c.width);
        }
    }
    for (ref Ins i : n.code) { oneOperation(ref n, mut ref o, ref i); }

    // The stubs, which push what the runtime needs to know and call it.
    List<Stub> stubs = copy(ref o.stubs);
    mut List<int> stub_at = [];
    for (ref Stub s : stubs) {
        add(mut ref stub_at, o.bytes.length);
        if (s.kind == 2) {
            fetch(ref n, mut ref o, 2, s.b);
            fetch(ref n, mut ref o, 0, s.a);
            emitBytes(mut ref o, [82, 80]);
        }
        one(mut ref o, 104);
        addNumber(mut ref o.bytes, s.line, 4);
        callTo(mut ref o, stop_units[s.kind]);
    }
    for (int k = 0; k < o.label_fixes.length; k++) {
        int at = o.label_fixes[k].at;
        int target = o.label_fixes[k].target;
        if (target < 0) {
            putNumber(mut ref o.bytes, at, stub_at[-1 - target] - at - 4);
        } else {
            putNumber(mut ref o.bytes, at, o.labels[target] - at - 4);
        }
    }
}

// Returns a complete executable file.
List<byte> generateNative(ref Tree p, Checker c, boolean linux) {
    mut Native n = Native {
        c: c, linux: linux, vars: [], owned: [], cells: [], constants: [], code: [], frame: 0, most: 0, labels: 0,
        body: 0, loop: 0, again: 0, after: 0, leave: 0, depth: 0, line: 0, quiet: true, current: -1, result: noSpot(),
        units: [], unit_ids: Map {}, texts: Map {}, data: []
    };
    for (int type = 0; type < n.c.types.rows.length; type++) {      // so that `sizeOf` can look it up
        if (caseCount(ref p, ref n.c.types, type) > 0) { nativeBoxed(ref p, mut ref n, type); }
    }
    mut Code o = Code {
        linux: linux, bytes: [], units: [], unit_fixes: [], labels: [], label_fixes: [], stubs: [], registers: Map {},
        saved: [], saved_at: 0
    };
    int begin = runtimeUnit(mut ref n, "$begin");
    int main = unitFor(mut ref n, "start", 0, 0);
    mut List<int> stop_units = [];
    for (String name : ["$overflow", "$zeroDivide", "$badIndex", "$tooDeep"]) {
        add(mut ref stop_units, runtimeUnit(mut ref n, ref name));
    }
    // The system starts here, with its own stack.
    emitBytes(mut ref o, [72, 137, 224, 72, 131, 236, 64, 72, 137, 4, 36]);
    callTo(mut ref o, begin);
    emitBytes(mut ref o, [72, 137, 196, 72, 131, 236, 64]);
    callTo(mut ref o, main);
    for (int unit = 0; unit < n.units.length; unit++) {         // more are added while this goes on
        nativeUnit(ref p, mut ref n, unit);
        while (o.units.length <= unit) { add(mut ref o.units, -1); }
        mut int line = 0;
        if (n.units[unit].kind == "function" && !n.quiet) { line = lineOf(p.decls[n.units[unit].id].at); }
        assemble(ref n, mut ref o, unit, line, ref stop_units);
    }
    for (int k = 0; k < o.unit_fixes.length; k++) {
        int at = o.unit_fixes[k].at;
        putNumber(mut ref o.bytes, at, o.units[o.unit_fixes[k].target] - at - 4);
    }
    if (linux) { return linuxFile(ref o.bytes, ref n.data); }
    return macFile(ref o.bytes, ref n.data);
}

// ---- Executable files ----
// Both have a page with headers, then the code, then the texts. The globals take no room in the file.

void addText(mut ref List<byte> out, ref String text, int size) {
    List<byte> bytes = toBytes(ref text);
    for (int i = 0; i < size; i++) {
        if (i < bytes.length) { add(mut ref out, bytes[i]); } else { add(mut ref out, 0); }
    }
}

void addNumbers(mut ref List<byte> out, ref List<long> values, int size) {
    for (long value : values) { addNumber(mut ref out, value, size); }
}

List<byte> joinParts(List<byte> header, ref List<byte> code, ref List<byte> data) {
    mut List<byte> out = header;
    while (out.length < 4096) { add(mut ref out, 0); }
    for (byte b : code) { add(mut ref out, b); }
    while (out.length % 4096 != 0) { add(mut ref out, 0); }
    for (byte b : data) { add(mut ref out, b); }
    while (out.length % 4096 != 0) { add(mut ref out, 0); }
    return out;
}

void macSegment(mut ref List<byte> out, ref String name, long address, long size, long from, long file_size, int access) {
    addNumbers(mut ref out, [25, 72], 4);
    addText(mut ref out, ref name, 16);
    addNumbers(mut ref out, [address, size, from, file_size], 8);
    addNumbers(mut ref out, [access, access, 0, 0], 4);
}

List<byte> macFile(ref List<byte> code, ref List<byte> data) {
    int code_size = roundUp(code.length + 4096, 4096);
    int data_size = roundUp(data.length, 4096);
    mut List<byte> h = [];
    addNumbers(mut ref h, [4277009103, 16777223, 3, 2, 5, 4 * 72 + 184, 1, 0], 4);
    macSegment(mut ref h, "__PAGEZERO", 0, codeBase(false), 0, 0, 0);
    macSegment(mut ref h, "__TEXT", codeBase(false), code_size, 0, code_size, 5);
    macSegment(mut ref h, "__TEXTS", dataBase(false), data_size, code_size, data_size, 1);
    macSegment(mut ref h, "__DATA", globalBase(false), 4096, code_size + data_size, 0, 3);
    addNumbers(mut ref h, [5, 184, 4, 42], 4);              // the registers at the start: all 0 but rip
    for (int i = 0; i < 21; i++) {
        if (i == 16) { addNumber(mut ref h, codeBase(false) + 4096, 8); } else { addNumber(mut ref h, 0, 8); }
    }
    return joinParts(h, ref code, ref data);
}

void linuxSegment(mut ref List<byte> out, int access, long from, long address, long file_size, long size) {
    addNumbers(mut ref out, [1, access], 4);
    addNumbers(mut ref out, [from, address, address, file_size, size, 4096], 8);
}

List<byte> linuxFile(ref List<byte> code, ref List<byte> data) {
    int code_size = roundUp(code.length + 4096, 4096);
    int data_size = roundUp(data.length, 4096);
    mut List<byte> h = [127, 69, 76, 70, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    addNumbers(mut ref h, [2, 62], 2);
    addNumber(mut ref h, 1, 4);
    addNumbers(mut ref h, [codeBase(true) + 4096, 64, 0], 8);
    addNumber(mut ref h, 0, 4);
    addNumbers(mut ref h, [64, 56, 4, 64, 0, 0], 2);
    linuxSegment(mut ref h, 5, 0, codeBase(true), code_size, code_size);
    linuxSegment(mut ref h, 4, code_size, dataBase(true), data_size, data_size);
    linuxSegment(mut ref h, 6, 0, globalBase(true), 0, 4096);
    addNumbers(mut ref h, [1685382481, 6], 4);              // the stack need not be executable
    addNumbers(mut ref h, [0, 0, 0, 0, 0, 16], 8);
    return joinParts(h, ref code, ref data);
}

// ---- Main ----

struct Job { String mode; String action; String file; List<byte> runtime; List<byte> source; }

// Splits the input into its first line, the runtime if there is one, and the program.
Result<Job> readJob() {
    List<byte> input = readBytes()?;
    mut List<byte> line = [];
    mut int at = 0;
    while (at < input.length && input[at] != 10) {
        add(mut ref line, input[at]);
        at += 1;
    }
    at += 1;
    String first = fromBytes(ref line)?;
    List<String> words = split(ref first, " ");
    mut int before = 2;                     // how many words come before the name of the file
    mut int runtime_size = 0;
    if (words.length > 3 && (words[1] == "mac" || words[1] == "linux")) {
        before = 3;
        runtime_size = parseInt(ref words[2])?;
    } else if (words.length < 3 || (words[1] != "build" && words[1] != "check")) {
        stop("The first line of the input is wrong. See the start of compiler/mote.mt.");
    }
    if (words[0] != "json" && words[0] != "text") {
        stop("The first line of the input is wrong. See the start of compiler/mote.mt.");
    }
    mut int rest = before;
    for (int i = 0; i < before; i++) { rest += countChars(ref words[i]); }
    mut List<byte> runtime = [];
    mut List<byte> source = [];
    while (at < input.length) {
        if (runtime.length < runtime_size) { add(mut ref runtime, input[at]); } else { add(mut ref source, input[at]); }
        at += 1;
    }
    if (source.length > 1048576) { stop("the file is over 1 MB"); }
    return Ok(Job {
        mode: copy(ref words[0]), action: copy(ref words[1]), file: slice(ref first, rest, countChars(ref first)),
        runtime: runtime, source: source
    });
}

// Where the first character is that is not valid UTF-8, or 0 if there is none.
long badPlace(ref List<byte> source) {
    mut int line = 1;
    mut int column = 1;
    mut int i = 0;
    while (i < source.length) {
        byte b = source[i];
        mut int size = 0;
        if (b > 0 && b < 128) { size = 1; }
        if (b >= 194 && b < 224) { size = 2; }
        if (b >= 224 && b < 240) { size = 3; }
        if (b >= 240 && b < 245) { size = 4; }
        if (size == 0 || i + size > source.length) { return place(line, column); }
        mut List<byte> one = [];
        for (int k = i; k < i + size; k++) { add(mut ref one, source[k]); }
        switch (fromBytes(ref one)) {
            case Ok(text) -> { }
            case Fail(message) -> { return place(line, column); }
        }
        if (b == 10) {
            line += 1;
            column = 1;
        } else {
            column += 1;
        }
        i += size;
    }
    return 0;
}

Result<void> finish(mut ref Errors errors, ref Job job) {
    printErrors(mut ref errors, ref job.file, job.mode == "json");
    if (errors.list.length > 0) { return Fail("there are errors"); }
    return Ok();
}

// Adds the declarations of one file to the tree. The names of `$` operations are read only if `trusted`.
Result<void> parseSource(mut ref Parser p, ref List<byte> source, boolean trusted) {
    mut Lexer l = Lexer {
        chars: chars(fromBytes(ref source)?), i: 0, line: 1, column: 1, words: copy(ref p.words), tokens: [],
        errors: copy(ref p.errors), trusted: trusted
    };
    lex(mut ref l);
    p.tokens = copy(ref l.tokens);
    p.errors = copy(ref l.errors);
    p.i = 0;
    parse(mut ref p);
    return Ok();
}

Result<void> main() {
    Job job = readJob()?;
    long bad = badPlace(ref job.source);
    if (bad > 0) {
        mut Errors errors = Errors { list: [], budget: 5_000_000 };
        report(mut ref errors, bad, "bad-encoding", "The file is not valid UTF-8 text.", "", "");
        return finish(mut ref errors, ref job);
    }
    boolean native = job.action == "mac" || job.action == "linux";
    mut Parser p = Parser {
        tokens: [], i: 0, words: languageWords(), tree: Tree { decls: [], exprs: [], types: [], calls: [] },
        errors: Errors { list: [], budget: 5_000_000 }, nest: 0, loops: 0, in_switch: false, no_struct: false,
        counters: []
    };
    if (native) { parseSource(mut ref p, ref job.runtime, true)?; }
    int trusted = p.tree.exprs.length;
    parseSource(mut ref p, ref job.source, false)?;
    boolean parsed = p.errors.list.length == 0;
    mut Checker c = makeChecker(ref p.tree);
    c.trusted = trusted;
    checkCalls(ref p.tree, mut ref c, mut ref p.errors);
    c.errors = copy(ref p.errors);
    // After a syntax error, too much may be missing to say anything useful about types.
    if (parsed) { check(ref p.tree, mut ref c, job.action != "check"); }
    if (c.errors.list.length > 0 || job.action == "check") { return finish(mut ref c.errors, ref job); }
    if (native) {
        writeBytes(generateNative(ref p.tree, c, job.action == "linux"));
    } else {
        print(generate(ref p.tree, c));
    }
    return Ok();
}
