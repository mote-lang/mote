// Prints what other files can use of one file: its public declarations with their contracts and the comments above
// them, but no bodies. All of it is copied from the source, so it may only be used if the syntax is right.

import messages;
import lexer;

struct Outline {
    List<String> lines;             // of the source
    List<String> parts;             // what was found so far
    int copied;                     // the lines up to this one were already looked at. The first is 1
    Map<String, boolean> used;      // the names before a `.`, which may be modules
}

boolean isComment(ref String line) { return lexer.startsWith(trim(ref line), "//"); }

// The source from the start of one token to the end of another.
String between(ref Outline o, ref lexer.Token first, ref lexer.Token last) {
    int from = messages.lineOf(first.at);
    int to = messages.lineOf(last.at);
    int end = messages.columnOf(last.at) - 1 + countChars(ref last.text);
    if (from == to) { return slice(ref o.lines[from - 1], messages.columnOf(first.at) - 1, end); }
    String start = copy(ref o.lines[from - 1]);
    mut String text = slice(ref start, messages.columnOf(first.at) - 1, countChars(ref start)) + "\n";
    for (int i = from + 1; i < to; i++) { text += o.lines[i - 1] + "\n"; }
    return text + slice(ref o.lines[to - 1], 0, end);
}

// The comment that ends right above a line.
String commentAbove(ref Outline o, int line) {
    mut int from = line;
    while (from - 1 > o.copied && isComment(ref o.lines[from - 2])) { from -= 1; }
    mut String text = "";
    for (int i = from; i < line; i++) { text += o.lines[i - 1] + "\n"; }
    return text;
}

// The token that ends the declaration that starts at `i`, without the body if it is a function.
int lastToken(ref List<lexer.Token> tokens, int i) {
    boolean bodied = tokens[i + 1].kind != "struct" && tokens[i + 1].kind != "enum";
    mut int depth = 0;
    for (int k = i; k < tokens.length; k++) {
        String kind = copy(ref tokens[k].kind);
        if (bodied && kind == "{" && depth == 0) { return k - 1; }
        if (kind == "(" || kind == "{" || kind == "[") { depth += 1; }
        if (kind == ")" || kind == "}" || kind == "]") { depth -= 1; }
        if (kind == "}" && depth == 0) { return k; }
    }
    return tokens.length - 1;
}

void addDeclaration(mut ref Outline o, ref List<lexer.Token> tokens, int i) {
    int last = lastToken(ref tokens, i);
    int line = messages.lineOf(tokens[i].at);
    int end = messages.lineOf(tokens[last].at);
    mut String text = commentAbove(ref o, line) + between(ref o, ref tokens[i], ref tokens[last]);
    if (tokens[last].kind != "}") {
        text += ";";
    } else {                                // a comment behind it on the same line belongs to it
        String whole = copy(ref o.lines[end - 1]);
        String rest = slice(ref whole, messages.columnOf(tokens[last].at), countChars(ref whole));
        if (isComment(ref rest)) { text += rest; }
    }
    for (int k = i; k < last; k++) {
        if (tokens[k].kind == "name" && tokens[k + 1].kind == ".") {
            put(mut ref o.used, copy(ref tokens[k].text), true);
        }
    }
    add(mut ref o.parts, text);
    o.copied = end;
}

// The imports that the public declarations mention.
String imports(ref Outline o, ref List<lexer.Token> tokens) {
    mut String text = "";
    mut int i = 0;
    while (tokens[i].kind == "import") {
        int first = i;
        while (tokens[i].kind != ";") { i += 1; }
        if (has(ref o.used, ref tokens[i - 1].text)) {
            text += between(ref o, ref tokens[first], ref tokens[i]) + "\n";
        }
        i += 1;
    }
    return text;
}

public String outlineOf(ref String source, ref List<lexer.Token> tokens) {
    mut Outline o = Outline { lines: split(ref source, "\n"), parts: [], copied: 0, used: Map {} };
    // A comment at the top is about the whole file, if something else than a declaration follows it.
    mut int top = 0;
    while (top < o.lines.length && isComment(ref o.lines[top])) { top += 1; }
    mut String about = "";
    if (top < o.lines.length && trim(ref o.lines[top]) == "") {
        about = commentAbove(ref o, top + 1);
        o.copied = top;
    }
    for (int i = 0; i < tokens.length; i++) {
        if (tokens[i].kind == "public") { addDeclaration(mut ref o, ref tokens, i); }
    }
    if (o.parts.length == 0) { add(mut ref o.parts, "// Nothing in this file is public."); }
    String imported = imports(ref o, ref tokens);
    if (imported != "") { insert(mut ref o.parts, 0, trim(ref imported)); }
    if (about != "") { insert(mut ref o.parts, 0, trim(ref about)); }
    return join(ref o.parts, "\n\n");
}
