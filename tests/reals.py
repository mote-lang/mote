"""Checks how Mote reads and prints `double` numbers against Python, on thousands of random and hard ones.

usage: python3 tests/reals.py [seed]
"""
import decimal
import pathlib
import random
import struct
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PROGRAM = """Result<void> main() {
    for (String line : split(trim(readInput()?), "\\n")) { print(parseDouble(ref line)?); }
    return Ok();
}"""
decimal.getcontext().prec = 1200
random.seed(int(sys.argv[1]) if len(sys.argv) > 1 else 5)


def number(bits):
    return struct.unpack("d", struct.pack("Q", bits))[0]


def with_point(x):
    text = format(x, "f")
    return text if "." in text else text + ".0"


def shortest(x):
    return with_point(decimal.Decimal(repr(x)))


numbers = [number(random.getrandbits(64) % 0x7FF0000000000000) for _ in range(6000)]
numbers += [random.random() * 10 ** random.randint(-8, 18) for _ in range(3000)]
numbers += [round(random.random() * 1000, random.randint(0, 6)) for _ in range(3000)]
numbers += [2.0 ** e for e in range(-1074, 1024)]
numbers += [number(bits) for bits in (0, 1, 2, 3, (1 << 52) - 1, 1 << 52, (1 << 52) + 1, 0x7FEFFFFFFFFFFFFF)]
cases = [(shortest(x), shortest(x)) for x in numbers]
for i in range(1500):  # half-way between two neighbours, and just above that: the hardest to round
    bits = random.getrandbits(62) % 0x7FE0000000000000 if i % 3 else random.getrandbits(53)
    middle = with_point((decimal.Decimal(number(bits)) + decimal.Decimal(number(bits + 1))) / 2)
    for text in middle, middle + "1", middle + "0" * 900 + "1":
        cases.append((text, shortest(float(text))))

source = ROOT / "build/numbers.mt"
source.write_text(PROGRAM)
subprocess.run([ROOT / "bin/mote", "build", source, "-o", ROOT / "build/numbers"], check=True)
r = subprocess.run([ROOT / "build/numbers"], input="\n".join(text for text, _ in cases), capture_output=True,
                   text=True, env={"MOTE_SECONDS": "60"})
answers = r.stdout.split("\n")[:-1]
wrong = [(text, want, got) for (text, want), got in zip(cases, answers) if want != got]
for text, want, got in wrong[:5]:
    print(f"FAIL {text}\n  expected {want}\n  got      {got}")
print(f"{len(answers)} of {len(cases)} numbers read and printed, {len(wrong)} wrong {r.stderr[:300]}")
sys.exit(bool(wrong or r.returncode or len(answers) != len(cases)))
