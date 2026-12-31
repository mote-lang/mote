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

from damage import damage

ROOT = pathlib.Path(__file__).resolve().parent.parent
rounds = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(10**6)
print(f"seed {seed}, {rounds} rounds")
# Freed memory is overwritten, so that using it is likely to be noticed.
ENV = {**os.environ, "MOTE_SECONDS": "5", "MOTE_MEGABYTES": "1000", "MOTE_CHECK_MEMORY": "1", "MOTE_JSON": "1"}
RUNTIME = (ROOT / "runtime/runtime.mt").read_bytes()
TARGET = "mac" if sys.platform == "darwin" else "linux"


def compiled(compiler, data):
    source = f"json {TARGET} {len(RUNTIME)} input\n".encode() + RUNTIME + data
    return subprocess.run([ROOT / compiler], input=source, capture_output=True, timeout=30,
                          env={**ENV, "MOTE_JSON": "0"})


def run(folder, name, program):
    pathlib.Path(folder, name).write_bytes(program)
    os.chmod(f"{folder}/{name}", 0o755)
    return subprocess.run([f"{folder}/{name}"], input=b"", capture_output=True, timeout=30, env=ENV)


def attempt(number):
    data = damage(random.Random(seed * 1_000_003 + number))
    r = compiled("build/mote-compiler", data)
    if r.returncode == 1:
        json.loads(r.stdout)
        return "rejected", data, ""
    if r.returncode != 0:
        return "bad", data, "the compiler: " + r.stderr.decode(errors="replace")[:3000]
    older = compiled(f"bootstrap/{TARGET}", data)
    with tempfile.TemporaryDirectory() as folder:
        new = run(folder, "new", r.stdout)
        if new.returncode not in (0, 1, 2) or (new.returncode and not new.stderr.startswith(b"{")):
            return "bad", data, f"running, exit {new.returncode}: " + new.stderr.decode(errors="replace")[:3000]
        if older.returncode == 0 and older.stdout != r.stdout:
            old = run(folder, "old", older.stdout)
            # How much work fits in the time and memory limits may differ.
            limited = b"out-of-" in old.stderr + new.stderr
            if not limited and (old.returncode, old.stdout, old.stderr) != (new.returncode, new.stdout, new.stderr):
                return "bad", data, "the older compiler's program differs:\n" + \
                    f"{old.stdout[-300:]} {old.stderr[:500]}\n{new.stdout[-300:]} {new.stderr[:500]}"
    return "accepted", data, ""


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
