"""Checks that two compilers give exactly the same answer, for good programs and for damaged ones.

usage: python3 tests/compare.py [rounds] [seed]

It compares the compiler in C with the first one in Mote, compiler/stages/1.mote. They must agree on
every byte: the C they write, and the errors that they report, as JSON and as text. Both are frozen,
so this matters after a change to the runtime, or a repair to both. Later stages may differ.
"""
import concurrent.futures
import os
import pathlib
import random
import subprocess
import sys

from damage import damage

ROOT = pathlib.Path(__file__).resolve().parent.parent
rounds = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(10**6)
ENV = {**os.environ, "MOTE_SECONDS": "60", "MOTE_MEGABYTES": "2000", "MOTE_CHECK_MEMORY": "1"}
print(f"seed {seed}, {rounds} rounds")


def answers(data, mode, action):
    options = (["--json"] if mode == "json" else []) + (["--check"] if action == "check" else [])
    c = subprocess.run([ROOT / "build/mote-seed-checked", *options], input=data, capture_output=True, timeout=60)
    m = subprocess.run([ROOT / "build/stage1"], input=f"{mode} {action} input\n".encode() + data,
                       capture_output=True, timeout=60, env=ENV)
    return (c.returncode, c.stdout), (m.returncode, m.stdout), m.stderr


def compare(job):
    name, data = job
    result = 1
    for mode, action in ("json", "build"), ("text", "check"):
        c, m, stderr = answers(data, mode, action)
        result = c[0]
        if c != m:
            return name, data, f"{mode} {action}: C gave {c[0]}, Mote gave {m[0]}\n{stderr.decode(errors='replace')[:500]}", c, m
    return name, data, "", result, None


def jobs():
    for path in sorted((ROOT / "tests").glob("*/*.mote")) + [ROOT / "compiler/stages/1.mote"]:
        yield str(path.relative_to(ROOT)), path.read_bytes()
    for number in range(rounds):
        yield f"round {number}", damage(random.Random(seed * 1_000_003 + number))


count = accepted = 0
with concurrent.futures.ThreadPoolExecutor() as pool:
    for name, data, problem, c, m in pool.map(compare, jobs()):
        if problem:
            folder = ROOT / "build"
            (folder / "different.mote").write_bytes(data)
            (folder / "different.c.txt").write_bytes(c[1])
            (folder / "different.mote.txt").write_bytes(m[1])
            pool.shutdown(cancel_futures=True)
            sys.exit(f"{name}: {problem}\nsaved to build/different.*")
        count += 1
        accepted += c == 0
print(f"the same answers for {count} programs, of which {accepted} were accepted")
