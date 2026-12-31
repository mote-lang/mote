"""Feeds damaged programs to the compiler. It must always answer, and never crash or hang.

If it accepts one, then the C compiler must accept the result too, and running it must end in one of
the ways that a Mote program can end, without leaking or misusing memory.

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
ENV = {**os.environ, "MOTE_SECONDS": "5", "MOTE_MEGABYTES": "1000", "MOTE_CHECK_MEMORY": "1", "MOTE_JSON": "1",
       "MallocScribble": "1", "MALLOC_PERTURB_": "85"}

def attempt(number):
    data = damage(random.Random(seed * 1_000_003 + number))
    r = subprocess.run([ROOT / "build/mote-compiler"], input=b"json build input\n" + data, capture_output=True,
                       timeout=30, env={**ENV, "MOTE_JSON": "0"})
    if r.returncode == 1:
        json.loads(r.stdout)
        return "rejected", data, ""
    if r.returncode != 0:
        return "bad", data, "the compiler: " + r.stderr.decode(errors="replace")[:3000]
    with tempfile.TemporaryDirectory() as folder:
        pathlib.Path(folder, "a.c").write_bytes(r.stdout)
        r = subprocess.run(["cc", "-std=gnu11", "-w", "-fsanitize=undefined", "-fno-sanitize-recover=all", "-I",
                            ROOT / "runtime", "-o", f"{folder}/a", f"{folder}/a.c", "-lm"], capture_output=True)
        if r.returncode:
            return "bad", data, "C: " + r.stderr.decode()[:3000]
        r = subprocess.run([f"{folder}/a"], input=b"", capture_output=True, timeout=30, env=ENV)
        if r.returncode not in (0, 1, 2) or (r.returncode and not r.stderr.startswith(b"{")):
            return "bad", data, f"running, exit {r.returncode}: " + r.stderr.decode(errors="replace")[:3000]
    return "accepted", data, ""


counts = {"rejected": 0, "accepted": 0}
with concurrent.futures.ThreadPoolExecutor() as pool:
    for number, (kind, data, problem) in enumerate(pool.map(attempt, range(rounds))):
        if kind == "bad":
            out = ROOT / "build" / "fuzz-failure.mote"
            out.write_bytes(data)
            print(problem)
            pool.shutdown(cancel_futures=True)
            sys.exit(f"failed in round {number}, saved to {out}")
        counts[kind] += 1
print(f"no crashes: {counts['rejected']} programs rejected, {counts['accepted']} accepted and run")
