// Functions for text that are not built in. Positions count characters from 0, as `find` and `slice` do.

public boolean contains(ref String s, ref String part) {
    switch (find(ref s, ref part)) {
        case Some(i) -> { return true; }
        case None -> { return false; }
    }
}

public boolean startsWith(ref String s, ref String start) {
    int size = countChars(ref start);
    return countChars(ref s) >= size && slice(ref s, 0, size) == start;
}

public boolean endsWith(ref String s, ref String end) {
    int size = countChars(ref end);
    int length = countChars(ref s);
    return length >= size && slice(ref s, length - size, length) == end;
}

// Where `part` first starts at `from` or later. There is nothing to find after the end.
public Option<int> findFrom(ref String s, ref String part, int from)
    requires from >= 0
{
    int length = countChars(ref s);
    if (from > length) { return None; }
    switch (find(slice(ref s, from, length), ref part)) {
        case Some(i) -> { return Some(from + i); }
        case None -> { return None; }
    }
}

// Where `part` last starts.
public Option<int> findLast(ref String s, ref String part) {
    List<byte> all = toBytes(ref s);
    List<byte> wanted = toBytes(ref part);
    for (int start = all.length - wanted.length; start >= 0; start--) {
        mut int same = 0;
        while (same < wanted.length && all[start + same] == wanted[same]) { same += 1; }
        if (same == wanted.length) {
            mut int position = 0;
            for (int i = 0; i < start; i++) {
                if (all[i] < 128 || all[i] >= 192) { position += 1; }       // the first byte of a character
            }
            return Some(position);
        }
    }
    return None;
}

// How often `part` occurs. Ones that overlap count once: "aaa" has one "aa".
public int count(ref String s, ref String part)
    requires part != ""
{
    return split(ref s, ref part).length - 1;
}

// Replaces every `old`.
public String replace(ref String s, ref String old, ref String by)
    requires old != ""
{
    return join(split(ref s, ref old), ref by);
}

public String repeat(ref String s, int times)
    requires times >= 0
{
    mut String all = "";
    for (int i = 0; i < times; i++) { all += s; }
    return all;
}

// Changes only the letters a to z.
public String upper(ref String s) { return moved(ref s, 97, 65); }

// Changes only the letters A to Z.
public String lower(ref String s) { return moved(ref s, 65, 97); }

// Moves the 26 letters that start at `from` to the ones that start at `to`.
String moved(ref String s, int from, int to) {
    mut List<byte> bytes = toBytes(ref s);
    for (int i = 0; i < bytes.length; i++) {
        int b = toInt(bytes[i]);
        if (b >= from && b < from + 26) { bytes[i] = toByte(b - from + to); }
    }
    switch (fromBytes(ref bytes)) {
        case Ok(text) -> { return text; }
        case Fail(message) -> { stop(ref message); }        // cannot happen: only ASCII letters changed
    }
}

// Adds `fill` before the text until it has `width` characters. Longer text stays as it is.
public String padStart(ref String s, int width, ref String fill)
    requires fill != ""
{
    return padding(ref s, width, ref fill) + s;
}

// The same, after the text.
public String padEnd(ref String s, int width, ref String fill)
    requires fill != ""
{
    return s + padding(ref s, width, ref fill);
}

String padding(ref String s, int width, ref String fill) {
    int length = countChars(ref s);
    if (width <= length) { return ""; }
    int missing = width - length;
    return slice(repeat(ref fill, (missing - 1) / countChars(ref fill) + 1), 0, missing);
}

boolean isSpace(byte b) { return b == 32 || b == 9 || b == 10 || b == 13; }

// Without spaces, tabs and line ends at the start.
public String trimStart(ref String s) {
    List<byte> bytes = toBytes(ref s);
    mut int i = 0;
    while (i < bytes.length && isSpace(bytes[i])) { i += 1; }
    return slice(ref s, i, countChars(ref s));
}

// The same, at the end.
public String trimEnd(ref String s) {
    List<byte> bytes = toBytes(ref s);
    mut int i = bytes.length;
    while (i > 0 && isSpace(bytes[i - 1])) { i -= 1; }
    return slice(ref s, 0, countChars(ref s) - (bytes.length - i));
}

// The lines, without their ends. A line end after the last line does not start another one.
public List<String> lines(ref String s) {
    mut List<String> all = split(ref s, "\n");
    if (all[all.length - 1] == "") { removeLast(mut ref all); }
    for (mut ref String line : all) {
        if (endsWith(ref line, "\r")) { line = slice(ref line, 0, countChars(ref line) - 1); }
    }
    return all;
}

// The parts between spaces, tabs and line ends. None of them is empty.
public List<String> words(ref String s) {
    String spaced = replace(replace(replace(ref s, "\t", " "), "\n", " "), "\r", " ");
    mut List<String> all = [];
    for (String word : split(ref spaced, " ")) {
        if (word != "") { add(mut ref all, word); }
    }
    return all;
}
