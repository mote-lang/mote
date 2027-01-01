"""Tests for the `mote` command: its exit codes, and what it writes where.

usage: python3 tests/command.py
"""
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
failures = 0
folder = tempfile.TemporaryDirectory()
os.chdir(folder.name)


def mote(*args, given="", **env):
    r = subprocess.run([ROOT / "bin/mote", *args], input=given, capture_output=True, text=True, timeout=60,
                       env={**os.environ, **env})
    return r.returncode, r.stdout, r.stderr


def check(name, good, detail):
    global failures
    if not good:
        failures += 1
        print(f"FAIL {name}: {detail}")


def write(name, text):
    pathlib.Path(name).write_text(text)
    return name


good = write("a good one.mt", 'Result<void> main() { print("got " + readInput()?); return Ok(); }')
bad = write("bad.mt", "void main() { print(x); }")
fails = write("fails.mt", 'Result<void> main() { print("a"); return Fail("no luck"); }')
stops = write("stops.mt", "void main() { List<int> a = []; print(a[0]); }")
endless = write("endless.mt", "void main() { while (true) { } }")
greedy = write("greedy.mt", "void main() { mut List<long> a = []; while (true) { add(mut ref a, 1); } }")
large = write("large.mt", " " * 1_100_000)

for _ in range(2):  # the second time, the program is already there
    r = mote("run", good, given="it")
    check("run", r == (0, "got it\n", ""), r)
r = mote("check", good)
check("check", r == (0, "", ""), r)
r = mote("check", "--json", good)
check("check --json", r[0] == 0 and json.loads(r[1]) == {"ok": True, "errors": []}, r)
r = mote("check", bad)
check("mistakes", r[0] == 3 and r[1].startswith("bad.mt:1:21: error [unknown-name]") and r[2] == "", r)
r = mote("check", "--json", bad)
check("mistakes --json", r[0] == 3 and json.loads(r[1])["errors"][0]["file"] == "bad.mt" and r[2] == "", r)
r = mote("run", bad)
check("run with mistakes", r[0] == 3 and r[1] == "" and "unknown-name" in r[2], r)
code = open(good).read()
r = mote("run", "-", given=code)
check("a program from the input", r == (0, "got \n", ""), r)
r = mote("check", "--json", "-", given=open(bad).read())
check("mistakes in the input", r[0] == 3 and json.loads(r[1])["errors"][0]["file"] == "input", r)
r = mote("run", "-", given='import std/strings;\nvoid main() { print(strings.upper("a")); }')
check("the library for a program from the input", r == (0, "A\n", ""), r)
r = mote("run", "-", given="")
check("an empty input", r[0] == 3 and "[no-main]" in r[2], r)
before = {p: p.stat().st_mtime_ns for p in [pathlib.Path("."), *(ROOT / "build").glob("*")]}
mote("run", good, given="x")
check("run leaves no file", before == {p: p.stat().st_mtime_ns for p in [pathlib.Path("."), *(ROOT / "build").glob("*")]}, "")
for given in b"no program", (ROOT / "build/mote-start").read_bytes()[:9000]:
    r = subprocess.run([ROOT / "build/mote-start"], input=given, capture_output=True)
    check("only complete programs are started", r.returncode in (3, 4) and r.stdout == b"", (given[:9], r))
r = mote("run", fails)
check("Fail", r == (1, "a\n", "failed: no luck\n"), r)
r = mote("run", stops)
check("stop", r[0] == 2 and "[bad-index]" in r[2], r)
r = mote("run", "--json", stops)
check("stop --json", r[0] == 2 and json.loads(r[2])["code"] == "bad-index", r)
r = mote("run", endless, MOTE_SECONDS="1")
check("time limit", r[0] == 2 and "[out-of-time]" in r[2], r)
r = mote("run", greedy)
check("memory limit", r[0] == 2 and "[out-of-memory]" in r[2], r)
r = mote("build", good, "-o", "program")
check("build", r == (0, "", ""), r)
r = subprocess.run(["./program"], input=b"x", capture_output=True)
check("the program that was built", r.stdout == b"got x\n", r)
r = mote("run", large)
check("too large", r[0] == 4 and "1 MB" in r[2], r)
r = mote("build", good, "-o", "other", PATH="/usr/bin:/bin", CC="false")
check("no C compiler is needed", r == (0, "", "") and os.access("other", os.X_OK), r)
r = mote("build", bad, "-o", "none")
check("mistakes leave no file", r[0] == 3 and not [f for f in os.listdir() if f.startswith("none")], r)
open("no-main.mt", "w").write("int f() { return 1; }\n")
r = mote("build", "no-main.mt", "-o", "none")
check("build without main", r[0] == 3 and r[1] == "" and "[no-main]" in r[2] and "stopped" not in r[2], r)
r = mote("build", good, "-o", "no/such/folder")
check("no place for the program", r[0] == 4 and r[1] == "" and "written" in r[2], r)
os.makedirs("app/lib/inner")
write("app/main.mt", "import lib/one;\nvoid main() { print(one.f()); }")
write("app/lib/one.mt", "import lib/inner/two;\npublic int f() { return two.g(); }")
write("app/lib/inner/two.mt", "public int g() { return 5; }")
r = mote("run", "app/main.mt")
check("imports", r == (0, "5\n", ""), r)
write("app/lib/inner/two.mt", "public int g() { return 6; }")
r = mote("run", "app/main.mt")
check("a changed import", r == (0, "6\n", ""), r)
os.chdir("app")
r = mote("build", "main.mt", "-o", "a")
check("imports from the folder itself", r == (0, "", "") and subprocess.check_output(["./a"]) == b"6\n", r)
os.chdir("..")
write("app/lib/inner/two.mt", "int g() { return x; }")
r = mote("check", "app/main.mt")
check("mistakes in imports", r[0] == 3 and "app/lib/inner/two.mt:1:18: error [unknown-name]" in r[1]
      and "app/lib/one.mt:2:29: error [private-name]" in r[1], r)
os.remove("app/lib/inner/two.mt")
r = mote("check", "--json", "app/main.mt")
errors = json.loads(r[1])["errors"]
check("no file for an import", r[0] == 3 and [(e["file"], e["code"]) for e in errors] == [("app/lib/one.mt", "unknown-module")], r)
write("secret.mt", "public int x() { return 1; }")
write("app/out.mt", "import ../secret;\nvoid main() { print(secret.x()); }")
r = mote("run", "app/out.mt")
check("an import cannot leave the folder", r[0] == 3 and "[bad-import]" in r[2], r)
write("word.mt", 'void main() { print("import"); } // import x;')
r = mote("run", "word.mt")
check("the word import alone", r == (0, "import\n", ""), r)
write("std.mt", 'import std/strings;\nvoid main() { print(strings.upper("a")); }')
os.makedirs("std")
write("std/strings.mt", "not Mote")
r = mote("run", "std.mt")
check("the library, and not a folder of the program", r == (0, "A\n", ""), r)
write("std.mt", 'import std/strings;\nvoid main() { print(strings.repeat("a", -1)); }')
r = mote("run", "std.mt")
check("a wrong call of the library", r[0] == 2 and "stopped at line 2 [broken-requires]" in r[2]
      and re.search(r"requirement at line \d+ of std/strings.mt", r[2]), r)
write("main.mt", "void main() requires 1 > 2 { }")
r = mote("run", "main.mt")
check("main with a requirement", r[0] == 2 and "stopped at line 1 [broken-requires]" in r[2], r)
write("std.mt", 'void main() { print("a".startsWith("a")); print(toUpperCase("a")); }')
r = mote("check", "std.mt")
check("errors point to the library", "call `strings.startsWith(...)`" in r[1] and "call `strings.upper(...)`" in r[1], r)
write("part.mt", '''// About the file.
// More about it.

import a/used;
import a/other;

// Of the struct.
public struct S {
    int x;      // inside
}

// Not shown: nobody else can use it.
int hidden() { return other.f(); }
// Of f.
public Option<used.T> f(ref String s,
                        int n)
    requires n > 0          // a note
    requires s != "{"
{
    return None;
}
public enum E { A, B }      // behind
''')
r = mote("outline", "part.mt")
check("outline", r == (0, '''// About the file.
// More about it.

import a/used;

// Of the struct.
public struct S {
    int x;      // inside
}

// Of f.
public Option<used.T> f(ref String s,
                        int n)
    requires n > 0          // a note
    requires s != "{";

public enum E { A, B }      // behind
''', ""), r)
r = mote("outline", "std/strings.mt")      # this folder has one too, which is not Mote
check("outline of a file with mistakes", r[0] == 3 and "std/strings.mt:1:" in r[1], r)
os.remove("std/strings.mt")
r = mote("outline", "std/strings")
check("outline of the library", r[0] == 0 and "public int count(ref String s, ref String part)\n    requires part" in r[1]
      and "padding" not in r[1], r)
r = mote("outline", "std/../../VERSION")
check("outline of nothing", r[0] == 4, r)
write("empty.mt", "")
r = mote("outline", "empty.mt")
check("outline of an empty file", r == (0, "// Nothing in this file is public.\n", ""), r)
r = mote("version")
check("version", r == (0, f"mote {(ROOT / 'VERSION').read_text()}", ""), r)
os.symlink(ROOT / "bin/mote", "link")
r = subprocess.run(["./link", "run", good], input="it", capture_output=True, text=True)
check("through a link", r.stdout == "got it\n", r)
for args in [], ["run"], ["fly", good], ["run", "none.mt"], ["build", good], ["run", good, bad], ["run", "-x", good]:
    r = mote(*args)
    check(f"usage {args}", r[0] == 4 and r[1] == "" and r[2], r)

print("the command: " + (f"{failures} failed" if failures else "passed"))
sys.exit(1 if failures else 0)
