// Turns source text into tokens.

import messages;

public struct Token {
    String kind;        // a symbol or a word of the language, exactly as written, or one of:
                        // `name`, `type name`, `whole number`, `number`, `text`, `bad`, `end`
    String text;        // exactly as in the source; a text includes its quotes
    long at;
}

public struct Lexer {
    int file;
    List<String> chars;
    int i;
    int line;
    int column;
    Map<String, String> words;      // what each word of the language is
    List<Token> tokens;
    messages.Errors errors;
    String number;                  // the value of a number that was not written in the usual way
    boolean trusted;                // this is the runtime, which may write names that start with `$`
}

public Map<String, String> languageWords() {
    mut Map<String, String> words = Map {};
    for (String w : split("int long double byte boolean", " ")) {
        put(mut ref words, w, "plain type");
    }
    String keywords = "struct enum void mut ref if else switch case default for while break continue return "
        + "true false requires ensures import public";
    for (String w : split(ref keywords, " ")) {
        put(mut ref words, w, "keyword");
    }
    String reserved = "class interface new this null static private var let const function fn try "
        + "catch throw module spawn unsafe";
    for (String w : split(ref reserved, " ")) {
        put(mut ref words, w, "reserved");
    }
    String symbols = "=== !== <<= -> => == != <= >= << && || += -= *= /= %= &= |= ^= ++ -- .. :: ?? ( ) { } [ ] ; , . : = < > "
        + "+ - * / % ! ? & | ^ ~";
    // `>>` is not one of them, because `List<List<int>>` ends like that. The parser puts it together.
    for (String s : split(ref symbols, " ")) {
        put(mut ref words, s, "symbol");
    }
    return words;
}

public boolean isDigit(ref String c) { return c >= "0" && c <= "9"; }
public boolean isSmall(ref String c) { return c >= "a" && c <= "z"; }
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
            messages.report(mut ref l.errors, messages.place(l.file, l.line, l.column), "habit-block-comment",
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
    long start = messages.place(l.file, l.line, l.column);
    int begin = l.i;
    String mark = ahead(ref l, 0);
    advance(mut ref l, 1);
    while (!ended(ref l) && ahead(ref l, 0) != mark && ahead(ref l, 0) != "\n") {
        if (ahead(ref l, 0) == "\\") {
            String next = ahead(ref l, 1);
            boolean known = next == "n" || next == "t" || next == "r" || next == "\"" || next == "\\";
            if (!known && mark == "\"") {
                messages.report(mut ref l.errors, messages.place(l.file, l.line, l.column), "bad-escape",
                                "This escape is not known.", "Use one of \\n \\t \\r \\\" \\\\.", "\\");
            }
            advance(mut ref l, 1);
            if (ended(ref l) || ahead(ref l, 0) == "\n") { break; }
        }
        advance(mut ref l, 1);
    }
    if (ended(ref l) || ahead(ref l, 0) == "\n") {
        messages.report(mut ref l.errors, start, "unfinished-text", "This text has no closing quote on the same line.",
                        "Close it with `\"`, and write \\n for a new line.", textFrom(ref l, begin));
        return;
    }
    advance(mut ref l, 1);
    if (mark == "'") {
        messages.report(mut ref l.errors, start, "habit-single-quote", "Text is written in double quotes.",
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

public String withoutMarks(ref String digits) { return join(split(ref digits, "_"), ""); }

// The value of a digit from 0 to f, or 99.
int digitValue(ref String c) {
    if (c == "") { return 99; }
    switch (find("0123456789abcdef0123456789ABCDEF", ref c)) {
        case Some(at) -> { return at % 16; }
        case None -> { return 99; }
    }
}

// Reads a number such as `0xFF` or `0b1010`, and leaves its digits in the usual form in `l.number`.
String lexOtherBase(mut ref Lexer l, int base) {
    long start = messages.place(l.file, l.line, l.column);
    int begin = l.i;
    advance(mut ref l, 2);
    mut long value = 0;
    mut boolean digits = true;
    mut boolean fits = true;
    mut boolean after_digit = false;
    while (isWord(ahead(ref l, 0))) {
        String c = ahead(ref l, 0);
        int digit = digitValue(ref c);
        if (c == "_") {
            if (!after_digit) { digits = false; }
        } else if (digit >= base) {
            digits = false;
        } else if (value > (9223372036854775807 - digit) / base) {
            fits = false;
        } else {
            value = value * base + digit;
        }
        after_digit = c != "_";
        advance(mut ref l, 1);
    }
    if (!digits || !after_digit) {
        messages.report(mut ref l.errors, start, "bad-number", "This number has a wrong digit, or none.",
                        "After `0x` come the digits 0 to 9 and a to f, after `0b` only 0 and 1. `_` stands between two digits.",
                        textFrom(ref l, begin));
    } else if (!fits) {
        messages.report(mut ref l.errors, start, "bad-number", "This number does not fit in a `long`.", "",
                        textFrom(ref l, begin));
    }
    l.number = toString(value);
    return "whole number";
}

String lexNumber(mut ref Lexer l) {
    if (ahead(ref l, 0) == "0") {
        String letter = ahead(ref l, 1);
        if (letter == "x" || letter == "X") { return lexOtherBase(mut ref l, 16); }
        if (letter == "b" || letter == "B") { return lexOtherBase(mut ref l, 2); }
    }
    long start = messages.place(l.file, l.line, l.column);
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
        messages.report(mut ref l.errors, start, "bad-number", "A number cannot contain letters.",
                        "Write the number in full, without a suffix or an exponent. Hexadecimal digits come after `0x`.",
                        textFrom(ref l, begin));
    } else if (!good) {
        messages.report(mut ref l.errors, start, "bad-number", "`_` in a number must have a digit on both sides.", "",
                        textFrom(ref l, begin));
    } else if (slice(ref whole, 0, 1) == "0" && countBytes(ref whole) > 1) {
        messages.report(mut ref l.errors, start, "bad-number", "A number cannot start with an extra 0.",
                        "Remove the 0 at the start.", textFrom(ref l, begin));
    } else if (kind == "whole number" && !fitsLong("-" + whole)) {
        messages.report(mut ref l.errors, start, "bad-number", "This number does not fit in a `long`.", "",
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

public void lex(mut ref Lexer l) {
    while (true) {
        skipSpaceAndComments(mut ref l);
        long at = messages.place(l.file, l.line, l.column);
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
                messages.report(mut ref l.errors, at, "bad-name", "A name must start with a letter.",
                                "Remove the `_` at the start.", ref word);
            }
        } else {
            kind = lexSymbol(ref l);
            if (kind == "") {
                advance(mut ref l, 1);
                messages.report(mut ref l.errors, at, "bad-character", "This character has no meaning in Mote.",
                                "Names use only the letters a to z, digits and `_`.", ref c);
                kind = "bad";       // the parser stops here too, at the same place, so it is reported once
            } else {
                advance(mut ref l, countBytes(ref kind));
            }
        }
        mut String text = textFrom(ref l, begin);
        if (l.number != "") {
            text = copy(ref l.number);
            l.number = "";
        }
        add(mut ref l.tokens, Token { kind: kind, text: text, at: at });
    }
}

public boolean startsWith(ref String text, ref String start) {
    int size = countChars(ref start);
    return countChars(ref text) >= size && slice(ref text, 0, size) == start;
}
