"""Tests for the compiler.

usage: python3 tests/run.py

tests/run/*.mt       must run. `//> text` marks each line that is printed.
tests/stop/*.mt      must stop. `//! code` marks the line where that happens.
tests/bad/*.mt       must be rejected. `//! code` marks each expected error, and there must be no others.
tests/syntax/*.mt    the same, for mistakes in the syntax. Several in one file also test that parsing goes on.
`//~ name` marks the similar name that an error suggests.

docs/*.md            every complete example must be accepted, so that the documents stay true.
"""
import concurrent.futures
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
LIMITS = {"MOTE_SECONDS": "60", "MOTE_MEGABYTES": "2000", "MOTE_CHECK_MEMORY": "1"}
failures = 0
passed = 0
TARGET = "mac" if sys.platform == "darwin" else "linux"
RUNTIME = (ROOT / "runtime/runtime.mt").read_bytes()


def compile_mote(source, action=TARGET):
    """Returns the exit code, and either an executable file or a list of errors."""
    if isinstance(source, str):
        source = source.encode()
    if action == TARGET:  # the first line of the input says what to do: see compiler/mote.mt
        source = f"json {TARGET} {len(RUNTIME)} input\n".encode() + RUNTIME + source
    else:
        source = f"json {action} input\n".encode() + source
    r = subprocess.run([ROOT / "build/mote-compiler"], input=source, capture_output=True, timeout=60,
                       env={**os.environ, **LIMITS})
    if r.returncode not in (0, 1) or (r.stderr and r.returncode == 0):
        return r.returncode or 99, [(0, "crash", r.stderr.decode(errors="replace")[:2000])]
    if r.returncode == 0 and action == TARGET:
        return 0, r.stdout
    data = json.loads(r.stdout)
    assert data["ok"] == (r.returncode == 0) == (not data["errors"])
    return r.returncode, data["errors"]


def lines_and_codes(errors):
    return [(e["line"], e["code"]) if isinstance(e, dict) else e for e in errors]


def check(name, good, detail=""):
    global failures, passed
    if good:
        passed += 1
    else:
        failures += 1
        print(f"FAIL {name}\n     {detail}")


def marks(source):
    return sorted((n, c) for n, line in enumerate(source.split("\n"), 1)
                  for c in re.findall(r"//! ([a-z-]+)", line))


def run_program(path):
    """Compiles and runs one program. Returns what is wrong with it, or an empty text."""
    source = path.read_text()
    code, out = compile_mote(source)
    if code:
        return str(lines_and_codes(out) if isinstance(out, list) else out)
    with tempfile.TemporaryDirectory() as folder:
        pathlib.Path(folder, "a").write_bytes(out)
        os.chmod(f"{folder}/a", 0o755)
        r = subprocess.run([f"{folder}/a"], input=b"", capture_output=True, timeout=60,
                           env={**os.environ, **LIMITS, "MOTE_JSON": "1"})
    wanted = "".join(line + "\n" for line in re.findall(r"//> (.*)", source))
    expected = marks(source)
    if r.stdout.decode() != wanted:
        return f"printed {r.stdout.decode()!r}\n     wanted  {wanted!r}\n     {r.stderr.decode()[:500]}"
    if not expected:
        return "" if r.returncode == 0 else f"exit {r.returncode}: {r.stderr.decode()[:1000]}"
    try:
        stopped = json.loads(r.stderr)
    except ValueError:
        return f"exit {r.returncode}: {r.stderr[:500]}"
    if expected[0][1] == "failed":
        return "" if r.returncode == 1 and stopped["failed"] else str(stopped)
    found = (stopped.get("line"), stopped.get("code"))
    return "" if r.returncode == 2 and [found] == expected else f"stopped with {found}, wanted {expected}"


programs = sorted((ROOT / "tests/run").glob("*.mt")) + sorted((ROOT / "tests/stop").glob("*.mt"))
with concurrent.futures.ThreadPoolExecutor() as pool:
    for path, problem in zip(programs, pool.map(run_program, programs)):
        check(f"{path.parent.name}/{path.name}", not problem, problem)

for path in sorted((ROOT / "tests/bad").glob("*.mt")) + sorted((ROOT / "tests/syntax").glob("*.mt")):
    source = path.read_text()
    code, errors = compile_mote(source)
    expected, found = marks(source), lines_and_codes(errors)
    missing = [e for e in expected if e not in found]
    extra = [e for e in found if e not in expected]
    check(path.name, code == 1 and not missing and not extra, f"missing {missing}, extra {extra}")
    if "//~" in source:
        expected = [(n, name) for n, line in enumerate(source.split("\n"), 1) for name in re.findall(r"//~ (\w+)", line)]
        found = [(e["line"], e["similar"]) for e in errors if "similar" in e]
        check(path.name + " similar names", found == expected, f"found {found}")

blocks = skipped = 0
for path in sorted((ROOT / "docs").glob("*.md")) + [ROOT / "README.md"]:
    text = path.read_text()
    for m in re.finditer(r"^```java\n(.*?)^```", text, re.S | re.M):
        source = m[1]
        name = f"{path.name}:{text[:m.start()].count(chr(10)) + 1}"
        if "..." in source or not re.search(r"[{;]", source):
            skipped += 1  # a sketch, not a complete example
            continue
        if "&mut" in source:  # shows the other way to write borrows that was considered
            source = re.sub(r"(?<!&)&(?=\w)", "ref ", source.replace("&mut ", "mut ref "))
        # Examples that use names from the text around them can only be checked for their syntax.
        whole = re.match(r"(struct|enum|[\w<>, ]+ \w+\()", source) and "void main()" in source
        if not re.match(r"(struct|enum|[\w<>, ]+ \w+\()", source):
            source = "void example() {\n" + source + "}\n"
        blocks += 1
        code, errors = compile_mote(source, "check" if whole else "syntax")
        check(name, code == 0, lines_and_codes(errors))
print(f"{blocks} examples in the docs checked, {skipped} sketches skipped")

# Input that is not a program at all, or is built to exhaust the compiler.
deep = 100_000
many = 3000
for name, source, code in [
    ("empty file", b"", None),
    ("not UTF-8", b"void main() { \xff }", "bad-encoding"),
    ("zero byte", b"void main() { \0 }", "bad-encoding"),
    ("deep brackets", b"void main() { int x = " + b"(" * deep, "too-deep"),
    ("deep minus", b"void main() { int x = " + b"- " * deep, "too-deep"),
    ("deep blocks", b"void main() { " + b"if (a) { " * deep, "too-deep"),
    ("deep types", b"List<" * deep, "too-deep"),
    ("long sum", b"void main() { int x = 1" + b" + 1" * deep + b"; }", "too-deep"),
    ("long else", b"void main() { if (true) { }" + b" else if (true) { }" * 20_000 + b" }", None),
    ("many structs", b"struct S0 { int x; } " + b"".join(b"struct S%d { S%d x; } " % (i + 1, i) for i in range(many)), None),
    ("many errors", b"void main() { " + b"a = 1; " * 1000 + b"}", "unknown-name"),
]:
    result, errors = compile_mote(source, "check")
    codes = [e[1] for e in lines_and_codes(errors)]
    check(name, codes == [] if code is None else code in codes, (result, lines_and_codes(errors)[:3]))

# Text from the source must appear only in the fields for it, and never break the JSON.
for source in ['void main() { evil"\n\\\t', "void main() { evil(); int x = evil; }", "struct Evil { Evil e; }"]:
    for e in compile_mote(source)[1]:
        check("quoted only", "evil" not in (e["message"] + e.get("fix", "")).lower(), e)

print(f"{passed} passed, {failures} failed")
sys.exit(1 if failures else 0)
