"""Feeds damaged programs to the compiler. It must always answer, and never crash or hang.

If it accepts one, running the result must end in one of the ways that a Mote program can end, without leaking
or misusing memory. The compiler in bootstrap/ gives a second opinion: a program that both accept must do
exactly the same. That catches mistakes made since the last `make freeze`, but not older ones.

usage: python3 tests/fuzz.py [rounds] [seed]
"""
import concurrent.futures
import json
import os
import pathlib
import random
import subprocess
import sys
import tempfile

from damage import damage, damage_project
from program import run_program_file

ROOT = pathlib.Path(__file__).resolve().parent.parent
rounds = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(10**6)
print(f"seed {seed}, {rounds} rounds")
# Freed memory is overwritten, so that using it is likely to be noticed.
ENV = {**os.environ, "MOTE_SECONDS": "5", "MOTE_MEGABYTES": "1000", "MOTE_CHECK_MEMORY": "1", "MOTE_JSON": "1"}
RUNTIME = (ROOT / "runtime/runtime.mt").read_bytes()
TARGET = "mac" if sys.platform == "darwin" else "linux"


def compiled(compiler, data, modules):
    lines = "".join(f"module {len(text)} {path}\n" for path, text in modules)
    source = (lines + f"json {TARGET} {len(RUNTIME)} input\n").encode() + RUNTIME + \
        b"".join(text for _, text in modules) + data
    return subprocess.run([ROOT / compiler], input=source, capture_output=True, timeout=30,
                          env={**ENV, "MOTE_JSON": "0"})


def run(folder, name, program):
    return run_program_file(f"{folder}/{name}", program, ENV, 30)


def attempt(number):
    kind, data, modules, problem = check(number)
    for path, text in modules:  # so that the file that is saved has everything
        data += f"\n// ---- the module {path} ----\n".encode() + text
    return kind, data, problem


def check(number):
    rng = random.Random(seed * 1_000_003 + number)
    data, modules = damage_project(rng) if number % 4 == 0 else (damage(rng), [])
    r = subprocess.run([ROOT / "build/mote-compiler"], input=b"json outline input\n" + data, capture_output=True,
                       timeout=30, env={**ENV, "MOTE_JSON": "0"})
    if r.returncode not in (0, 1):
        return "bad", data, modules, "the outline: " + r.stderr.decode(errors="replace")[:3000]
    r = compiled("build/mote-compiler", data, modules)
    if r.returncode == 1:
        json.loads(r.stdout)
        return "rejected", data, modules, ""
    if r.returncode != 0:
        return "bad", data, modules, "the compiler: " + r.stderr.decode(errors="replace")[:3000]
    older = compiled(f"bootstrap/{TARGET}", data, modules)
    with tempfile.TemporaryDirectory() as folder:
        new = run(folder, "new", r.stdout)
        if new.returncode not in (0, 1, 2) or (new.returncode and not new.stderr.startswith(b"{")):
            return "bad", data, modules, f"running, exit {new.returncode}: " + new.stderr.decode(errors="replace")[:3000]
        if older.returncode == 0 and older.stdout != r.stdout:
            old = run(folder, "old", older.stdout)
            # How much work fits in the time and memory limits may differ.
            limited = b"out-of-" in old.stderr + new.stderr
            if not limited and (old.returncode, old.stdout, old.stderr) != (new.returncode, new.stdout, new.stderr):
                return "bad", data, modules, "the older compiler's program differs:\n" + \
                    f"{old.stdout[-300:]} {old.stderr[:500]}\n{new.stdout[-300:]} {new.stderr[:500]}"
    return "accepted", data, modules, ""


counts = {"rejected": 0, "accepted": 0}
with concurrent.futures.ThreadPoolExecutor() as pool:
    for number, (kind, data, problem) in enumerate(pool.map(attempt, range(rounds))):
        if kind == "bad":
            out = ROOT / "build" / "fuzz-failure.mt"
            out.write_bytes(data)
            print(problem)
            pool.shutdown(cancel_futures=True)
            sys.exit(f"failed in round {number}, saved to {out}")
        counts[kind] += 1
print(f"no crashes: {counts['rejected']} programs rejected, {counts['accepted']} accepted and run")
