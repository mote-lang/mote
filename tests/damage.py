"""Makes damaged copies of the test programs, for fuzz.py."""
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
sources = [p.read_text() for p in sorted((ROOT / "tests").glob("*/*.mt"))]
modules = [p.read_text() for p in sorted((ROOT / "tests/modules").rglob("*.mt"))]
sources = [re.sub("1_000_000; i|100_000; i", "1_000; i", s) for s in sources]
good = [i for i, p in enumerate(sorted((ROOT / "tests").glob("*/*.mt"))) if p.parent.name in ("run", "stop")]
tokens = [re.findall(r"\w+|\"[^\"\n]*\"|\s+|.", s) for s in sources]
words = sorted({t for ts in tokens for t in ts} | {t for s in modules for t in re.findall(r"\w+", s)})


# Programs of several files: for each, the path and the text of every file, main.mt first.
projects = [sorted(((str(p.relative_to(folder))[:-3], p.read_text()) for p in folder.rglob("*.mt")),
                   key=lambda file: file[0] != "main") for folder in sorted((ROOT / "tests/modules").iterdir())]


def damage_project(rng):
    """Returns the damaged main.mt and the list of modules. One or two of the files are damaged."""
    files = [(path, text.encode()) for path, text in rng.choice(projects + projects[-2:])]
    for _ in range(rng.randint(1, 2)):
        k = rng.randrange(len(files))
        files[k] = (files[k][0], damage(rng, files[k][1].decode(errors="replace")))
    return files[0][1], files[1:]


def damage(rng, text=None):
    gentle = rng.random() < 0.7  # one small change to a good program is often still accepted
    t = list(tokens[rng.choice(good)] if gentle else rng.choice(tokens))
    if text is not None:
        t = re.findall(r"\w+|\"[^\"\n]*\"|\s+|.", text) or [" "]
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
