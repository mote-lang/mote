// What the compiler knows about the library that comes with Mote, in std/: only enough to point to it.

// The function of std/strings that does what this name says, or an empty text. The second list has names from other
// languages. `tests/run.py` checks that the first has every function of std/strings.
String inStrings(ref String name) {
    String own = "contains startsWith endsWith findFrom findLast count replace repeat upper lower padStart padEnd "
        + "trimStart trimEnd lines words";
    for (String w : split(ref own, " ")) {
        if (w == name) { return w; }
    }
    String others = "includes:contains lastIndexOf:findLast replaceAll:replace toUpperCase:upper toUpper:upper "
        + "toLowerCase:lower toLower:lower padLeft:padStart padRight:padEnd splitlines:lines lstrip:trimStart "
        + "rstrip:trimEnd";
    for (String w : split(ref others, " ")) {
        List<String> pair = split(ref w, ":");
        if (pair[0] == name) { return copy(ref pair[1]); }
    }
    return "";
}

// How to use the library instead of a function or method that does not exist, or `other` if it has none like it.
public String fixFor(ref String name, ref String other) {
    String found = inStrings(ref name);
    if (found == "") { return copy(ref other); }
    return "For text, write `import std/strings;` at the top, and call `strings." + found + "(...)`.";
}
