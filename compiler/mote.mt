// The Mote compiler, written in Mote. It reads one program and writes an executable file or a list of errors.
//
// The first line of its input says what to do:
//
//     json mac 41234 input
//
// The first word is `json` or `text`, for the errors. The second is the system that the file is for, `mac`,
// `linux`, or `arm` for Linux on 64-bit ARM. Then comes the size in bytes of the runtime, runtime/runtime.mt. The rest is the name of the
// program's file, for the messages. The runtime itself follows on the next line, and the program after it.
//
// To look only for errors, the second word is `check`, or `syntax` to look at nothing but the syntax. Then there
// is no runtime, and no size:
//
//     json check input
//
// In the same way, `outline` prints what other files can use of this one: see outline.mt.
//
// A program that imports other files needs them too. Each has a line before all this, with its size in bytes and
// its path, or `-` instead of the size if there is no such file. Their text follows the runtime, in the same order.
// The compiler cannot open files, so `imports` asks it which ones are missing: it prints one path on each line.
//
//     module 1200 shop/prices
//     json mac 41234 main.mt
//
// It ends with code 0 if the program was accepted, 1 if there were errors, and 2 if something else
// went wrong. It can only use what the compiler in bootstrap/ understands: see docs/COMPILER.md.
//
// This file reads the job and calls the parts, which are modules: messages, lexer, syntax, parser, outline,
// typing, check/ and native/. To compile the compiler, all of them are given in the order of their paths.

import messages;
import lexer;
import syntax;
import parser;
import outline;
import check/checker;
import check/program;
import check/instances;
import native/executable;

struct Module { String path; List<byte> source; }

struct Job {
    String mode;
    String action;
    String file;
    List<byte> runtime;
    List<Module> modules;
    List<String> absent;            // modules that were asked for, but have no file
    List<byte> source;
}

void badJob() { stop("The first line of the input is wrong. See the start of compiler/mote.mt."); }

// The text from `at` to the end of the line. Moves on to the next line.
Result<String> readLine(ref List<byte> input, mut ref List<int> at) {
    mut List<byte> line = [];
    while (at[0] < input.length && input[at[0]] != 10) {
        add(mut ref line, input[at[0]]);
        at[0] += 1;
    }
    at[0] += 1;
    return fromBytes(ref line);
}

List<byte> readPart(ref List<byte> input, mut ref List<int> at, int size) {
    mut List<byte> part = [];
    while (at[0] < input.length && part.length < size) {
        add(mut ref part, input[at[0]]);
        at[0] += 1;
    }
    if (part.length > 1048576) { stop("the file is over 1 MB"); }
    return part;
}

// Splits the input into its first lines, the runtime if there is one, the modules and the program.
Result<Job> readJob() {
    List<byte> input = readBytes()?;
    mut List<int> at = [0];                 // one number, in a list so that a function can change it
    mut String first = readLine(ref input, mut ref at)?;
    mut List<Module> modules = [];
    mut List<int> sizes = [];
    mut List<String> absent = [];
    while (lexer.startsWith(ref first, "module ")) {
        List<String> words = split(ref first, " ");
        if (words.length != 3) { badJob(); }
        if (modules.length + absent.length == 200) { stop("a program can import at most 200 files"); }
        if (words[1] == "-") {
            add(mut ref absent, copy(ref words[2]));
        } else {
            add(mut ref sizes, parseInt(ref words[1])?);
            add(mut ref modules, Module { path: copy(ref words[2]), source: [] });
        }
        first = readLine(ref input, mut ref at)?;
    }
    List<String> words = split(ref first, " ");
    if (words.length < 3 || (words[0] != "json" && words[0] != "text")) { badJob(); }
    mut int before = 2;                     // how many words come before the name of the file
    mut List<byte> runtime = [];
    if (words[1] == "mac" || words[1] == "linux" || words[1] == "arm") {
        before = 3;
        if (words.length < 4) { badJob(); }
        runtime = readPart(ref input, mut ref at, parseInt(ref words[2])?);
    } else if (words[1] != "syntax" && words[1] != "check" && words[1] != "imports" && words[1] != "outline") {
        badJob();
    }
    mut int rest = before;
    for (int i = 0; i < before; i++) { rest += countChars(ref words[i]); }
    for (int i = 0; i < modules.length; i++) { modules[i].source = readPart(ref input, mut ref at, sizes[i]); }
    return Ok(Job {
        mode: copy(ref words[0]), action: copy(ref words[1]), file: slice(ref first, rest, countChars(ref first)),
        runtime: runtime, modules: modules, absent: absent, source: readPart(ref input, mut ref at, 2147483647)
    });
}

// Where the first character is that is not valid UTF-8, or 0 if there is none.
long badPlace(int file, ref List<byte> source) {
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
        if (size == 0 || i + size > source.length) { return messages.place(file, line, column); }
        mut List<byte> one = [];
        for (int k = i; k < i + size; k++) { add(mut ref one, source[k]); }
        switch (fromBytes(ref one)) {
            case Ok(text) -> { }
            case Fail(message) -> { return messages.place(file, line, column); }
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

// Is this a part of the library that comes with Mote? Its files are not in the folder of the program.
boolean isStandard(ref String path) { return lexer.startsWith(ref path, "std/"); }

// How messages name each file. A path in an import starts at the folder of the program.
List<String> fileNames(ref Job job) {
    mut List<String> parts = split(ref job.file, "/");
    parts[parts.length - 1] = "";
    String folder = join(ref parts, "/");
    mut List<String> files = [copy(ref job.file)];
    for (ref Module m : job.modules) {
        if (isStandard(ref m.path)) {
            add(mut ref files, m.path + ".mt");
        } else {
            add(mut ref files, folder + m.path + ".mt");
        }
    }
    return files;
}

Result<void> finish(mut ref messages.Errors errors, ref Job job) {
    messages.printErrors(mut ref errors, fileNames(ref job), job.mode == "json");
    if (errors.list.length > 0) { return Fail("there are errors"); }
    return Ok();
}

// Adds the declarations of one file to the tree. The names of `$` operations are read only if `trusted`.
Result<void> parseSource(mut ref parser.Parser p, int file, ref List<byte> source, boolean trusted) {
    mut lexer.Lexer l = lexer.Lexer {
        file: file, chars: chars(fromBytes(ref source)?), i: 0, line: 1, column: 1, words: copy(ref p.words),
        tokens: [], errors: copy(ref p.errors), number: "", trusted: trusted
    };
    lexer.lex(mut ref l);
    p.tokens = copy(ref l.tokens);
    p.errors = copy(ref l.errors);
    p.i = 0;
    parser.parse(mut ref p);
    return Ok();
}

// Prints the path of each import that was not given, once.
void printMissing(ref syntax.Tree p, ref Job job) {
    mut Map<String, boolean> known = Map {};
    for (ref String path : p.paths) { put(mut ref known, copy(ref path), true); }
    for (ref String path : job.absent) { put(mut ref known, copy(ref path), true); }
    for (ref syntax.Import i : p.imports) {
        if (!has(ref known, ref i.path)) {
            print(ref i.path);
            put(mut ref known, copy(ref i.path), true);
        }
    }
}

// Does the file `from` import `wanted`, directly or through others?
boolean reaches(ref syntax.Tree p, int from, int wanted, mut ref Map<int, boolean> seen) {
    if (from == wanted) { return true; }
    if (from < 0 || has(ref seen, from)) { return false; }
    put(mut ref seen, from, true);
    for (ref syntax.Import i : p.imports) {
        if (messages.fileOf(i.at) == from && reaches(ref p, checker.findPath(ref p.paths, ref i.path), wanted,
                                                     mut ref seen)) {
            return true;
        }
    }
    return false;
}

// Returns whether every import has a file.
boolean checkImports(ref syntax.Tree p, mut ref messages.Errors errors) {
    mut boolean complete = true;
    for (ref syntax.Import i : p.imports) {
        int file = checker.findPath(ref p.paths, ref i.path);
        if (file < 0) {
            complete = false;
            if (isStandard(ref i.path)) {
                messages.report(mut ref errors, i.at, "unknown-module", "The library of Mote has no such part.",
                                "Its parts are listed in section 19 of docs/SYNTAX.md.", ref i.path);
                continue;
            }
            messages.report(mut ref errors, i.at, "unknown-module", "There is no file for this import.",
                            "Paths start at the folder of the program: `import shop/prices;` is the file "
                                + "shop/prices.mt.",
                            ref i.path);
        } else {
            mut Map<int, boolean> seen = Map {};
            if (reaches(ref p, file, messages.fileOf(i.at), mut ref seen)) {
                messages.report(mut ref errors, i.at, "import-cycle", "This file and the imported one need each other.",
                                "Move what both need to a third file.", ref i.path);
            }
        }
    }
    return complete;
}

Result<void> main() {
    Job job = readJob()?;
    mut long bad = badPlace(0, ref job.source);
    for (int i = 0; i < job.modules.length && bad == 0; i++) { bad = badPlace(i + 1, ref job.modules[i].source); }
    if (bad > 0) {
        if (job.action == "imports") { return Ok(); }
        mut messages.Errors errors = messages.Errors { list: [], budget: 5_000_000 };
        messages.report(mut ref errors, bad, "bad-encoding", "The file is not valid UTF-8 text.", "", "");
        return finish(mut ref errors, ref job);
    }
    boolean native = job.action == "mac" || job.action == "linux" || job.action == "arm";
    mut parser.Parser p = parser.Parser {
        tokens: [], i: 0, imports: Map {}, words: lexer.languageWords(),
        tree: syntax.Tree { paths: [""], imports: [], decls: [], exprs: [], types: [], calls: [] },
        errors: messages.Errors { list: [], budget: 5_000_000 }, nest: 0, loops: 0, in_switch: false, no_struct: false,
        counters: [], functions: []
    };
    if (native) { parseSource(mut ref p, 0, ref job.runtime, true)?; }
    int trusted = p.tree.exprs.length;
    int trusted_decls = p.tree.decls.length;
    parseSource(mut ref p, 0, ref job.source, false)?;
    for (int i = 0; i < job.modules.length; i++) {
        add(mut ref p.tree.paths, copy(ref job.modules[i].path));
        parseSource(mut ref p, i + 1, ref job.modules[i].source, false)?;
    }
    if (job.action == "imports") {
        printMissing(ref p.tree, ref job);
        return Ok();
    }
    if (job.action == "outline" && p.errors.list.length == 0) {
        print(outline.outlineOf(fromBytes(ref job.source)?, ref p.tokens));
        return Ok();
    }
    if (job.action == "syntax" || job.action == "outline") { return finish(mut ref p.errors, ref job); }
    boolean parsed = p.errors.list.length == 0;
    boolean complete = checkImports(ref p.tree, mut ref p.errors);
    mut checker.Checker c = checker.makeChecker(ref p.tree);
    c.trusted = trusted;
    c.trusted_decls = trusted_decls;
    checker.checkCalls(ref p.tree, mut ref c, mut ref p.errors);
    c.errors = copy(ref p.errors);
    // After a syntax error, too much may be missing to say anything useful about types.
    if (parsed && complete) { program.check(ref p.tree, mut ref c, native); }
    if (c.errors.list.length == 0) { instances.makeInstances(mut ref p.tree, mut ref c); }
    if (c.errors.list.length > 0 || !native) { return finish(mut ref c.errors, ref job); }
    writeBytes(executable.generateNative(ref p.tree, c, job.action != "mac", job.action == "arm"));
    return Ok();
}
