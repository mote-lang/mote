// Errors: where they are, how they are collected, and how they are printed.

// last four fields, so that a hostile name or comment cannot pass as a message.

public struct Error {
    long at;                // the file, line and column in one number: see `place`
    long related;           // 0 if there is none
    String code;
    String message;
    String fix;             // empty if there is none
    String quoted;
    String expected;
    String found;
    String similar;         // a name that exists, and may be the one that was meant
}

public struct Errors {
    List<Error> list;
    int budget;             // what `suggest` may still do, so that a hostile program cannot keep it busy
}

// Files are numbered: 0 is the program, and the runtime too, and the modules follow.
public long place(int file, int line, int column) {
    return toLong(file) * 100_000_000_000_000 + toLong(line) * 10_000_000 + column;
}
public int fileOf(long at) { return toInt(at / 100_000_000_000_000); }
public int lineOf(long at) { return toInt(at / 10_000_000 % 10_000_000); }
public int columnOf(long at) { return toInt(at % 10_000_000); }

// The file and line in one number that fits in an `int`, for the runtime. See `$stopWith` there.
public int codeLine(long at) { return fileOf(at) * 2_000_000 + lineOf(at); }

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

public void reportRelated(mut ref Errors errors, long at, ref String code, ref String message, ref String fix,
                          ref String quoted, long related) {
    addError(mut ref errors, Error {
        at: at, related: related, code: copy(ref code), message: copy(ref message), fix: copy(ref fix),
        quoted: shorten(ref quoted), expected: "", found: "", similar: ""
    });
}

public void report(mut ref Errors errors, long at, ref String code, ref String message, ref String fix,
                   ref String quoted) {
    reportRelated(mut ref errors, at, ref code, ref message, ref fix, ref quoted, 0);
}

public void reportTypes(mut ref Errors errors, long at, ref String code, ref String message, ref String fix,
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
public void suggest(mut ref Errors errors, long at, ref String name, ref List<String> names) {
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

public void printErrors(mut ref Errors errors, ref List<String> files, boolean json) {
    errors.list = inOrder(ref errors.list);
    mut String out = "";
    if (json) {
        out += "{\"ok\": " + toString(errors.list.length == 0) + ", \"errors\": [";
    }
    for (int i = 0; i < errors.list.length; i++) {
        String line = toString(lineOf(errors.list[i].at));
        String column = toString(columnOf(errors.list[i].at));
        String file = copy(ref files[fileOf(errors.list[i].at)]);
        long related = errors.list[i].related;
        String other = copy(ref files[fileOf(related)]);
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
                out += ", \"column\": " + toString(columnOf(related)) + jsonField("file", ref other) + "}";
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
                out += toString(columnOf(related));
                if (other != file) { out += " of " + other; }
                out += "\n";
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
