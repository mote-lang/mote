"""Tests for the compiler.

usage: python3 tests/run.py [seed | mote | native]
  seed  the compiler written in C, built with checks (the default)
  mote  the compiler written in Mote, which must behave in the same way
  native  the same compiler, making executable files itself instead of C

tests/run/*.mt       must run. `//> text` marks each line that is printed.
tests/stop/*.mt      must stop. `//! code` marks the line where that happens.
tests/bad/*.mt       must be rejected. `//! code` marks each expected error, and there must be no others.
tests/syntax/*.mt    the same, for mistakes in the syntax. Several in one file also test that parsing goes on.
A file that starts with `// Since stage N` uses something that the compiler in C does not have, and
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
WHICH = sys.argv[1] if len(sys.argv) > 1 else "seed"
LIMITS = {"MOTE_SECONDS": "60", "MOTE_MEGABYTES": "2000", "MOTE_CHECK_MEMORY": "1"}
failures = 0
passed = 0


TARGET = "mac" if sys.platform == "darwin" else "linux"
RUNTIME = (ROOT / "runtime/runtime.mt").read_bytes()


def compile_mote(source, check=False, json_output=True, options=()):
    """Returns the exit code, and either C or a list of errors."""
    if isinstance(source, str):
        source = source.encode()
    if WHICH == "seed":
        command = [ROOT / "build/mote-seed-checked", *(["--json"] if json_output else []),
                   *(["--check"] if check else []), *options]
    else: # the first line of the input says what to do: see compiler/mote.mt
        command = [ROOT / "build/mote-compiler"]
        native = WHICH == "native" and not check
        source = f"{'json' if json_output else 'text'} {TARGET} {len(RUNTIME)} input\n".encode() + RUNTIME + source \
            if native else f"{'json' if json_output else 'text'} {'check' if check else 'build'} input\n".encode() + source
    r = subprocess.run(command, input=source, capture_output=True, timeout=60, env={**os.environ, **LIMITS})
    if r.returncode not in (0, 1) or (r.stderr and r.returncode == 0):
        return r.returncode or 99, [(0, "crash", r.stderr.decode(errors="replace")[:2000])]
    if r.returncode == 0 and WHICH == "native" and not check:
        return 0, r.stdout
    if not json_output or (r.returncode == 0 and not check and "--syntax-only" not in options):
        return r.returncode, r.stdout.decode()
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


def ampersand(source):
    return re.sub(r"\bref ", "&", re.sub(r"\bmut ref ", "&mut ", source))


def marks(source):
    return sorted((n, c) for n, line in enumerate(source.split("\n"), 1)
                  for c in re.findall(r"//! ([a-z-]+)", line))


def is_newer(path):
    return WHICH == "seed" and path.read_text().startswith("// Since stage")


def run_program(path):
    """Compiles and runs one program. Returns what is wrong with it, or an empty text."""
    source = path.read_text()
    code, out = compile_mote(source)
    if code:
        return str(lines_and_codes(out) if isinstance(out, list) else out)
    with tempfile.TemporaryDirectory() as folder:
        if WHICH == "native":
            pathlib.Path(folder, "a").write_bytes(out)
            os.chmod(f"{folder}/a", 0o755)
        else:
            c = pathlib.Path(folder, "a.c")
            c.write_text(out)
            r = subprocess.run(["cc", "-std=gnu11", "-w", "-O1", "-fsanitize=undefined",
                                "-fno-sanitize-recover=all", "-I", ROOT / "runtime", "-o", f"{folder}/a", c, "-lm"],
                               capture_output=True)
            if r.returncode:
                return "the C compiler refused it: " + r.stderr.decode()[:1000]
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
programs = [p for p in programs if not is_newer(p)]
with concurrent.futures.ThreadPoolExecutor() as pool:
    for path, problem in zip(programs, pool.map(run_program, programs)):
        check(f"{path.parent.name}/{path.name}", not problem, problem)
if WHICH == "seed":
    for path in programs:
        code, errors = compile_mote(ampersand(path.read_text()), True, options=["--ampersand"])
        check(path.name + " with &", code == 0, lines_and_codes(errors))

for path in sorted((ROOT / "tests/bad").glob("*.mt")) + sorted((ROOT / "tests/syntax").glob("*.mt")):
    options = ["--ampersand"] if path.stem.endswith("ampersand") else []
    if is_newer(path) or (options and WHICH != "seed"):
        continue
    source = path.read_text()
    code, errors = compile_mote(source, False, options=options)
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
        if "&mut" in source and WHICH != "seed":
            continue
        # Examples that use names from the text around them can only be checked for their syntax.
        whole = re.match(r"(struct|enum|[\w<>, ]+ \w+\()", source) and "void main()" in source
        if not whole and WHICH != "seed":
            continue
        if not re.match(r"(struct|enum|[\w<>, ]+ \w+\()", source):
            source = "void example() {\n" + source + "}\n"
        blocks += 1
        options = ([] if whole else ["--syntax-only"]) + (["--ampersand"] if "&mut" in source else [])
        code, errors = compile_mote(source, True, options=options)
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
    result, errors = compile_mote(source, True)
    codes = [e[1] for e in lines_and_codes(errors)]
    check(name, codes == [] if code is None else code in codes, (result, lines_and_codes(errors)[:3]))

# Text from the source must appear only in the fields for it, and never break the JSON.
for source in ['void main() { evil"\n\\\t', "void main() { evil(); int x = evil; }", "struct Evil { Evil e; }"]:
    for e in compile_mote(source)[1]:
        check("quoted only", "evil" not in (e["message"] + e.get("fix", "")).lower(), e)

print(f"{passed} passed, {failures} failed")
sys.exit(1 if failures else 0)
