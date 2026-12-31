"""Tests for the parser.

tests/ok/*.mote   must be accepted.
tests/bad/*.mote  must be rejected. `//! code` marks each line where an error is expected, and there
                  must be no others. Several mistakes in one file also test that parsing goes on.
docs/*.md         every complete example must be accepted, so that the documents stay true.
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PARSER = ROOT / "build" / "mote-parse-checked"
failures = 0
passed = 0


def parse(source, *options):
    if isinstance(source, str):
        source = source.encode()
    r = subprocess.run([PARSER, "--json", *options], input=source, capture_output=True, timeout=20)
    if r.returncode not in (0, 1):
        return r.returncode, [("crash", r.stderr.decode(errors="replace")[:2000])]
    data = json.loads(r.stdout)
    assert data["ok"] == (r.returncode == 0) == (not data["errors"])
    return r.returncode, [(e["line"], e["code"]) for e in data["errors"]]


def check(name, good, detail=""):
    global failures, passed
    if good:
        passed += 1
    else:
        failures += 1
        print(f"FAIL {name}\n     {detail}")


def ampersand(source):
    return re.sub(r"\bref ", "&", re.sub(r"\bmut ref ", "&mut ", source))


for path in sorted((ROOT / "tests/ok").glob("*.mote")):
    source = path.read_text()
    code, errors = parse(source)
    check(path.name, code == 0, errors)
    code, errors = parse(ampersand(source), "--ampersand")
    check(path.name + " with &", code == 0, errors)

for path in sorted((ROOT / "tests/bad").glob("*.mote")):
    source = path.read_text()
    expected = [(n, c) for n, line in enumerate(source.split("\n"), 1)
                for c in re.findall(r"//! ([a-z-]+)", line)]
    options = ["--ampersand"] if path.stem.endswith("ampersand") else []
    code, errors = parse(source, *options)
    missing = [e for e in expected if e not in errors]
    extra = [e for e in errors if e not in expected]
    check(path.name, code == 1 and not missing and not extra, f"missing {missing}, extra {extra}")

blocks = skipped = 0
for path in sorted((ROOT / "docs").glob("*.md")):
    text = path.read_text()
    for m in re.finditer(r"^```java\n(.*?)^```", text, re.S | re.M):
        source = m[1]
        name = f"{path.name}:{text[:m.start()].count(chr(10)) + 1}"
        if "..." in source or not re.search(r"[{;]", source):
            skipped += 1  # a sketch, not a complete example
            continue
        if not re.match(r"(struct|enum|[\w<>, ]+ \w+\()", source):
            source = "void example() {\n" + source + "}\n"
        blocks += 1
        options = ["--syntax-only"] + (["--ampersand"] if "&mut" in source else [])
        code, errors = parse(source, *options)
        check(name, code == 0, errors)
print(f"{blocks} examples in the docs checked, {skipped} sketches skipped")

# Input that is not a program at all, or is built to exhaust the parser.
deep = 100_000
for name, source, code in [
    ("empty file", b"", None),
    ("not UTF-8", b"void main() { \xff }", "bad-encoding"),
    ("zero byte", b"void main() { \0 }", "bad-encoding"),
    ("deep brackets", b"void main() { int x = " + b"(" * deep, "too-deep"),
    ("deep minus", b"void main() { int x = " + b"- " * deep, "too-deep"),
    ("deep blocks", b"void main() { " + b"if (a) { " * deep, "too-deep"),
    ("deep types", b"List<" * deep, "too-deep"),
    ("long sum", b"void main() { int x = 1" + b" + 1" * deep + b"; }", "too-deep"),
    ("long else", b"void main() { if (a) { }" + b" else if (a) { }" * 50_000 + b" }", None),
]:
    result, errors = parse(source)
    codes = [e[1] for e in errors]
    check(name, codes == [] if code is None else code in codes, (result, errors[:3]))

# Text from the source must appear only in the `quoted` field, and never break the JSON.
r = subprocess.run([PARSER, "--json"], input='void main() { evil"\n\\\t'.encode(), capture_output=True)
for e in json.loads(r.stdout)["errors"]:
    check("quoted only", "evil" not in e["message"] + e.get("fix", ""), e)

print(f"{passed} passed, {failures} failed")
sys.exit(1 if failures else 0)
