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
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
rounds = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(10**6)
print(f"seed {seed}, {rounds} rounds")
# Freed memory is overwritten, so that using it is likely to be noticed.
ENV = {**os.environ, "MOTE_SECONDS": "5", "MOTE_MEGABYTES": "1000", "MOTE_CHECK_MEMORY": "1", "MOTE_JSON": "1",
       "MallocScribble": "1", "MALLOC_PERTURB_": "85"}

sources = [p.read_text() for p in sorted((ROOT / "tests").glob("*/*.mote"))]
sources = [re.sub("1_000_000; i|100_000; i", "1_000; i", s) for s in sources]
good = [i for i, p in enumerate(sorted((ROOT / "tests").glob("*/*.mote"))) if p.parent.name in ("run", "stop")]
tokens = [re.findall(r"\w+|\"[^\"\n]*\"|\s+|.", s) for s in sources]
words = sorted({t for ts in tokens for t in ts})


def damage(rng):
    gentle = rng.random() < 0.7  # one small change to a good program is often still accepted
    t = list(tokens[rng.choice(good)] if gentle else rng.choice(tokens))
    for _ in range(1 if gentle else rng.randint(1, 8)):
        at = rng.randrange(len(t))
        what = rng.randrange(7)
        if what == 0:
            del t[at:at + rng.randint(1, 5)]
        elif what == 1:
            t.insert(at, rng.choice(words))
        elif what == 2:
            t[at] = rng.choice(words)
        elif what == 3 and not gentle:
            t = t[:at + 1]
        elif what in (3, 4):  # names and numbers from the same program
            places = [i for i, x in enumerate(t) if re.match(r"\w", x)] or [0]
            t[rng.choice(places)] = t[rng.choice(places)]
        elif what == 5:  # repeat or remove a whole line
            text = "".join(t).split("\n")
            n = rng.randrange(len(text))
            text[n:n + 1] = rng.choice([[], [text[n], text[n]], [text[n], rng.choice(text)]])
            t = re.findall(r"\w+|\"[^\"\n]*\"|\s+|.", "\n".join(text))
        else:
            other = rng.choice(tokens)
            start = rng.randrange(len(other))
            t[at:at] = other[start:start + rng.randint(1, 20)]
        t = t or [" "]
    data = bytearray("".join(t).encode())
    if data and not gentle and rng.random() < 0.2:
        data[rng.randrange(len(data))] = rng.randrange(256)
    return bytes(data)


def attempt(number):
    data = damage(random.Random(seed * 1_000_003 + number))
    r = subprocess.run([ROOT / "build/mote-seed-checked", "--json"], input=data, capture_output=True, timeout=20)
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
