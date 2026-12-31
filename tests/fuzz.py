"""Feeds damaged programs to the parser. It must always answer, and never crash or hang.

usage: python3 tests/fuzz.py [rounds] [seed]
"""
import json
import pathlib
import random
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PARSER = ROOT / "build" / "mote-parse-checked"
rounds = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
seed = int(sys.argv[2]) if len(sys.argv) > 2 else random.randrange(10**6)
rng = random.Random(seed)
print(f"seed {seed}, {rounds} rounds")

sources = [p.read_text() for p in (ROOT / "tests").glob("*/*.mote")]
tokens = [re.findall(r"\w+|\"[^\"\n]*\"|\s+|.", s) for s in sources]
words = sorted({t for ts in tokens for t in ts})

for i in range(rounds):
    t = list(rng.choice(tokens))
    for _ in range(rng.randint(1, 8)):
        at = rng.randrange(len(t))
        what = rng.randrange(5)
        if what == 0:
            del t[at:at + rng.randint(1, 5)]
        elif what == 1:
            t.insert(at, rng.choice(words))
        elif what == 2:
            t[at] = rng.choice(words)
        elif what == 3:
            t = t[:at + 1]
        else:
            other = rng.choice(tokens)
            start = rng.randrange(len(other))
            t[at:at] = other[start:start + rng.randint(1, 20)]
        t = t or [" "]
    data = bytearray("".join(t).encode())
    if data and rng.random() < 0.2:
        data[rng.randrange(len(data))] = rng.randrange(256)
    r = subprocess.run([PARSER, "--json"], input=bytes(data), capture_output=True, timeout=10)
    good = r.returncode in (0, 1)
    if good:
        json.loads(r.stdout)
    else:
        out = ROOT / "build" / "fuzz-failure.mote"
        out.write_bytes(data)
        print(r.stderr.decode(errors="replace")[:3000])
        sys.exit(f"crash after {i} rounds, saved to {out}")
print("no crashes")
