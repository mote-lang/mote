"""Feeds damaged programs to the compiler. It must always answer, and never crash or hang.

If it accepts one, then the C compiler must accept the result too, and running it must end in one of
the ways that a Mote program can end, without leaking or misusing memory. The executable file that Mote
makes itself must do exactly the same.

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

RUNTIME = (ROOT / "runtime/runtime.mt").read_bytes()
TARGET = "mac" if sys.platform == "darwin" else "linux"


def compiled(first_line, data):
    return subprocess.run([ROOT / "build/mote-compiler"], input=first_line + b"\n" + data, capture_output=True,
                          timeout=30, env={**ENV, "MOTE_JSON": "0"})


def attempt(number):
    data = damage(random.Random(seed * 1_000_003 + number))
    r = compiled(b"json build input", data)
    native = compiled(f"json {TARGET} {len(RUNTIME)} input".encode(), RUNTIME + data)
    if r.returncode != native.returncode or (r.returncode and r.stdout != native.stdout):
        return "bad", data, "the compiler answers differently: " + native.stderr.decode(errors="replace")[:3000]
    if r.returncode == 1:
        json.loads(r.stdout)
        return "rejected", data, ""
    if r.returncode != 0:
        return "bad", data, "the compiler: " + r.stderr.decode(errors="replace")[:3000]
    with tempfile.TemporaryDirectory() as folder:
        pathlib.Path(folder, "n").write_bytes(native.stdout)
        os.chmod(f"{folder}/n", 0o755)
        pathlib.Path(folder, "a.c").write_bytes(r.stdout)
        r = subprocess.run(["cc", "-std=gnu11", "-w", "-fsanitize=undefined", "-fno-sanitize-recover=all", "-I",
                            ROOT / "runtime", "-o", f"{folder}/a", f"{folder}/a.c", "-lm"], capture_output=True)
        if r.returncode:
            return "bad", data, "C: " + r.stderr.decode()[:3000]
        r, n = [subprocess.run([f"{folder}/{name}"], input=b"", capture_output=True, timeout=30, env=ENV)
                for name in "an"]
        for x in r, n:
            if x.returncode not in (0, 1, 2) or (x.returncode and not x.stderr.startswith(b"{")):
                return "bad", data, f"running, exit {x.returncode}: " + x.stderr.decode(errors="replace")[:3000]
        # How much work fits in the time and memory limits may differ.
        limited = b"out-of-" in r.stderr + n.stderr
        if not limited and (r.returncode, r.stdout, r.stderr) != (n.returncode, n.stdout, n.stderr):
            return "bad", data, f"C and native differ:\n{r.stdout[-300:]} {r.stderr[:500]}\n{n.stdout[-300:]} {n.stderr[:500]}"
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
