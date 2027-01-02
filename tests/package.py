"""Tests a package as somebody who downloaded it: unpacks it far from this repository, and uses only what is in it.

usage: python3 tests/package.py [package.tar.gz]        (without one, it packs the compiler that was just built)
"""
import os
import pathlib
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
failures = 0


def check(name, good, detail=""):
    global failures
    if not good:
        failures += 1
        print(f"FAIL {name}: {detail}")


with tempfile.TemporaryDirectory() as folder:
    folder = pathlib.Path(folder)
    if len(sys.argv) > 1:
        archive = pathlib.Path(sys.argv[1]).resolve()
    else:
        subprocess.run([sys.executable, ROOT / "tools/package.py", "--try", folder], check=True)
        archive = next(folder.glob("*.tar.gz"))
    place = folder / "a place"              # with a space, as some people have
    place.mkdir()
    with tarfile.open(archive) as tar:
        tar.extractall(place)
    home = next(place.iterdir())
    (folder / "mote").symlink_to(home / "bin/mote")     # as in a folder of PATH
    work = folder / "work"
    work.mkdir()
    clean = {k: v for k, v in os.environ.items() if not k.startswith("MOTE_")}

    def mote(*args, given=""):
        r = subprocess.run([folder / "mote", *args], input=given, capture_output=True, text=True, timeout=60,
                           cwd=work, env=clean)
        return r.returncode, r.stdout, r.stderr

    r = mote("version")
    check("version", r == (0, f"mote {(ROOT / 'VERSION').read_text().strip()}\n", ""), r)
    r = mote("guide")
    guide, reference = (ROOT / "docs/FOR_AGENTS.md").read_text(), r[1].rstrip("\n").split("SYNTAX.md is ")[-1]
    check("guide", r[0] == 0 and r[1].startswith(guide) and r[2] == "" and pathlib.Path(reference).is_file(), r)
    r = mote("run", home / "examples/items.mt")
    check("the first example", r[0] == 0 and r[1].startswith("1700\npen\nbook\n"), r)
    upper = 'import std/strings;\nvoid main() { print(strings.upper("a")); }'
    r = mote("run", "-", given=upper)
    check("a program that uses the library", r == (0, "A\n", ""), r)
    library = sorted(p.relative_to(ROOT).as_posix() for p in (ROOT / "std").rglob("*.mt"))
    check("the whole library", library == sorted(p.relative_to(home).as_posix() for p in (home / "std").rglob("*.mt")))
    for part in library:
        r = mote("outline", part[:-3])
        check(f"outline of {part}", r[0] == 0 and "public " in r[1] and r[2] == "", r)

    # The server of the examples, on a port that is free here.
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    source = (home / "examples/server.mt").read_text()
    (work / "server.mt").write_text(source.replace("http.serve(8080,", f"http.serve({port},"))
    r = mote("build", "server.mt", "-o", "server")
    check("build a server", r == (0, "", ""), r)
    if r[0] == 0:
        server = subprocess.Popen([work / "server"], env={**clean, "MOTE_ALLOW": f"listen:{port}"})
        try:
            def ask(path):
                opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
                for attempt in range(100):
                    try:
                        return opener.open(f"http://127.0.0.1:{port}{path}", timeout=20).read()
                    except OSError as e:        # it may not listen yet
                        problem = e
                        time.sleep(0.1)
                return problem
            for path, answer in ("/", b"visit 1\n"), ("/", b"visit 2\n"), ("/upper?text=pen", b"PEN\n"):
                got = ask(path)
                check(f"the server at {path}", got == answer, got)
        finally:
            server.kill()
            server.wait()

    # A package that was not unpacked completely must not blame the program.
    for lost in "std", "runtime":
        shutil.move(home / lost, folder / lost)
        for args in ["run", "-"], ["check", "-"], ["outline", "std/strings"]:
            r = mote(*args, given=upper)
            check(f"{args[0]} without {lost}", r[0] == 4 and r[1] == "" and "not complete" in r[2], r)
        shutil.move(folder / lost, home / lost)

print("the package: " + (f"{failures} failed" if failures else "passed"))
sys.exit(1 if failures else 0)
