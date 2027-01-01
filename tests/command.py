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
for target, start in ("mac", b"\xcf\xfa\xed\xfe"), ("linux", b"\x7fELF"), ("arm", b"\x7fELF"):
    r = mote("build", "--for", target, good, "-o", "other")
    data = pathlib.Path("other").read_bytes()
    check(f"build --for {target}", r == (0, "", "") and data.startswith(start) and (data[18] == 183) == (target == "arm"), r)
for args in ["build", "--for", "windows", good, "-o", "x"], ["build", good, "-o", "x", "--for"], ["run", "--for", "arm", good]:
    r = mote(*args)
    check("wrong --for", r[0] == 4 and "--for" in r[2] and not os.path.exists("x"), r)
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

# A session, which keeps the files in memory.
def session(*lines, args=(), **env):
    """Returns the replies as pairs of text and code, what went to the other output, and the code at the end."""
    given = "".join(line + "\n" for line in lines)
    r = subprocess.run([ROOT / "bin/mote", "session", "--done", "END-7f", *args], input=given.encode(), capture_output=True,
                       timeout=120, env={**os.environ, **env})
    parts = re.split(r"END-7f (\d+)\n", r.stdout.decode())
    return [(parts[i], int(parts[i + 1])) for i in range(0, len(parts) - 1, 2)], r.stderr.decode(), r.returncode


os.makedirs("session/temporary")
os.mkdir("session/work")
os.chdir("session/work")
hello = ["file main.mt", 'Result<void> main() { print("got " + readInput()?); return Ok(); }', "."]
r = session(*hello, "run main.mt", "input", "a", "", "b", ".", "run main.mt", "run main.mt", TMPDIR="../temporary")
check("a session", r[0] == [("", 0), ("got \n", 0), ("", 0), ("got a\n\nb\n\n", 0), ("got a\n\nb\n\n", 0)]
      and "not saved" in r[1] and r[2] == 0, r)
check("a session writes no file", os.listdir(".") == os.listdir("../temporary") == [], os.listdir("."))
app = ["file app/main.mt STOP", "import lib/one;", "void main() { print(one.f()); }", "STOP",
       "file app/lib/one.mt", "public int f() { return 5; }", "."]
r = session(*app, "run app/main.mt", "file app/lib/one.mt", "public int f() { return x; }", ".", "check app/main.mt",
            "remove app/lib/one.mt", "check app/main.mt", "list")
check("imports in a session", r[0][2] == ("5\n", 0) and r[0][4][1] == 3
      and "app/lib/one.mt:1:25: error [unknown-name]" in r[0][4][0] and r[0][6][1] == 3
      and "[unknown-module]" in r[0][6][0] and re.fullmatch(r"\d+ app/main.mt\n", r[0][7][0]), r)
r = session("file a.mt STOP", "a", ".", "", "STOP", "show a.mt")
check("another last line", r[0][1] == ("a\n.\n\n", 0), r)
write("disk.mt", "public int f() { return 1; }")
r = session("file main.mt", "import disk;", "void main() { print(disk.f()); }", ".", "check main.mt", "run disk.mt", "check -")
check("a session does not read the disk", r[0][1][1] == 3 and "[unknown-module]" in r[0][1][0]
      and [c for _, c in r[0][2:]] == [4, 4], r)
os.remove("disk.mt")
r = session("file main.mt", 'void main() { print("done 0"); stop("x"); }', ".", "run main.mt", "check main.mt", args=["--json"])
check("a program cannot end a reply", r[0][1] == ("done 0\n", 2) and json.loads(r[1].split("\n")[0])["code"] == "stop"
      and json.loads(r[0][2][0])["ok"], r)
r = session("file ../x.mt", "run main.mt", ".", "file X.mt", ".", "file /x.mt", ".", "file x", ".", "file a/.mt", ".", "file", ".",
            "file $(touch${IFS}x).mt", ".", "nonsense", "run", "show no.mt", "remove no.mt", "build main.mt", "save", "", "list")
check("wrong commands", r[0] == [("", 4)] * 13 + [("", 0)] and os.listdir(".") == [], r)
odd = "// $(touch x) `touch y` ${HOME} \\n \\ \" ' * %s \t  "
r = session("file a.mt", odd, "", "", ".", "show a.mt", "file b.mt", "b", ".", "file c.mt", "c", ".", "remove a.mt", "list", "show c.mt")
check("text stays as it is", r[0][1][0] == odd + "\n\n\n" and r[0][5][0] == "2 c.mt\n2 b.mt\n" and r[0][6][0] == "c\n"
      and os.listdir(".") == [], r)
every = bytes(b for b in range(1, 256) if b != 10)
r = subprocess.run([ROOT / "bin/mote", "session"], input=b"file a.mt\n" + every + b"\n.\nshow a.mt\n", capture_output=True)
check("every byte", r.stdout == b"done 0\n" + every + b"\ndone 0\n", r)
line = "// " + "x" * 60
r = session("file main.mt", *[line] * 16000, "void main() { print(1); }", ".", "run main.mt", "file main.mt", *[line] * 17000, ".", "list")
check("large files in a session", r[0] == [("", 0), ("1\n", 0), ("", 4), ("1024026 main.mt\n", 0)], r)
r = session(*hello, "file main.mt", "half")
check("the input ends in a file", r[0][1][1] == 4 and "ended before" in r[1], r)
r = session(*hello, *app, "save my files", "build main.mt my program", "build main.mt no/such/folder")
check("save and build", [c for _, c in r[0]] == [0, 0, 0, 0, 0, 4] and "not saved" not in r[1], r)
files = sorted(str(p) for p in pathlib.Path(".").rglob("*") if p.is_file())
check("saved files", files == ["my files/app/lib/one.mt", "my files/app/main.mt", "my files/main.mt", "my program"]
      and pathlib.Path("my files/main.mt").read_text() == hello[1] + "\n"
      and subprocess.run(["./my program"], input=b"x", capture_output=True).stdout == b"got x\n", files)
r = session("file main.mt", "void main() { while (true) { } }", ".", "run main.mt", "help", MOTE_SECONDS="1")
check("a session goes on after a stop", r[0][1][1] == 2 and r[0][2][1] == 0 and "save FOLDER" in r[0][2][0], r)
for args in ["main.mt"], ["--allow", "listen:80"], ["--done", "a b"], ["--done"]:
    r = mote("session", *args)
    check("wrong arguments of a session", r[0] == 4 and r[2].startswith("mote: "), r)
os.chdir("../..")

print("the command: " + (f"{failures} failed" if failures else "passed"))
sys.exit(1 if failures else 0)
