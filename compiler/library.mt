// What the compiler knows about the library that comes with Mote, in std/: only enough to point to it.

// The function in `own` that does what this name says, or an empty text. `others` has names from other languages.
String inLibrary(ref String name, ref String own, ref String others) {
    for (String w : split(ref own, " ")) {
        if (w == name) { return w; }
    }
    for (String w : split(ref others, " ")) {
        List<String> pair = split(ref w, ":");
        if (pair[0] == name) { return copy(ref pair[1]); }
    }
    return "";
}

// How to use the library instead of a function or method that does not exist, or `other` if it has none like it.
// `tests/run.py` checks that the lists have every function of std/strings, std/lists and std/http.
public String fixFor(ref String name, ref String other) {
    String strings = "contains startsWith endsWith findFrom findLast count replace repeat upper lower padStart padEnd "
        + "trimStart trimEnd lines words";
    String text = inLibrary(ref name, ref strings,
        "includes:contains lastIndexOf:findLast replaceAll:replace toUpperCase:upper toUpper:upper "
            + "toLowerCase:lower toLower:lower padLeft:padStart padRight:padEnd splitlines:lines lstrip:trimStart "
            + "rstrip:trimEnd");
    String lists = "reverse indexOf contains unique sortBy";
    String list = inLibrary(ref name, ref lists, "reversed:reverse includes:contains distinct:unique dedup:unique sorted:sortBy sortWith:sortBy");
    String http = "serve parameter text html json";
    String server = inLibrary(ref name, ref http, "listen:serve createServer:serve listenAndServe:serve");
    if (server != "" && text == "" && list == "") {
        return "For a server, write `import std/http;` at the top, and call `http." + server + "(...)`.";
    }
    mut String fix = "";
    if (text != "") {
        fix = "For text, write `import std/strings;` at the top, and call `strings." + text + "(...)`.";
        if (list != "") { fix += " "; }
    }
    if (list != "") {
        fix += "For a list, write `import std/lists;` at the top, and call `lists." + list + "(...)`.";
    }
    if (fix == "") { return copy(ref other); }
    return fix;
}
