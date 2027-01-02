"""Makes sure that the compiler can always be rebuilt from its history, one stored version after the other.

A version of the compiler can be lost for ever if its source uses something that no earlier stored compiler
understands. Git keeps the chain: each version that `make freeze` stored has a tag, bootstrap-1, bootstrap-2 and so on.
The first is the last commit that still has the compiler in C. Up to bootstrap-5 git has the compilers themselves, and
later only their checksums, in bootstrap/checksums.txt. That is enough, because the same source gives the same bytes.

usage: python3 tests/chain.py [--from-c] [--no-tag-yet] [--keep]
                                         rebuilds every version with the one before it. --from-c starts from C,
                                         without believing any stored compiler. --no-tag-yet is for a pull
                                         request, which gets its tag when it is merged. --keep puts the
                                         compilers that it made into bootstrap/, so that `make` can use them
       python3 tests/chain.py store      stores the compilers in build/for-* (make freeze)
       python3 tests/chain.py commit     checks what is about to be committed (.githooks/pre-commit)
       python3 tests/chain.py tag        gives the last commit a tag if it stored a compiler (post-commit)
"""
import hashlib
import os
import pathlib
import re
import subprocess
import sys
import tempfile

from program import TARGET

ROOT = pathlib.Path(__file__).resolve().parent.parent
MAIN, RUNTIME = "compiler/mote.mt", "runtime/runtime.mt"
SYSTEMS = ["mac", "linux", "arm"]                # the first versions have no compiler for ARM
SUMS = "bootstrap/checksums.txt"
folder = tempfile.TemporaryDirectory()
count = 0


def git(*args, check=True):
    r = subprocess.run(["git", *args], cwd=ROOT, capture_output=True)
    if check and r.returncode:
        sys.exit(f"git {' '.join(args)}: {r.stderr.decode()}")
    return r.stdout if r.returncode == 0 else None


def read(version, path):
    """A file from a commit, or from what is about to be committed if the version is empty."""
    return git("show", f"{version}:{path}")


def modules(version):
    """The other files of the compiler, in the same order as in the Makefile. The first versions have none."""
    names = git("ls-tree", "-r", "--name-only", version, "compiler/") if version else git("ls-files", "compiler/")
    return sorted(name for name in names.decode().split() if name.endswith(".mt") and name != MAIN)


def compiled(compiler, version, target=TARGET):
    """Builds the compiler of a version with the given one. Returns the new one, or None and the reason."""
    global count
    count += 1
    program = pathlib.Path(folder.name, f"compiler{count}")
    program.write_bytes(compiler)
    program.chmod(0o755)
    source, runtime = read(version, MAIN), read(version, RUNTIME)
    parts = [(name[len("compiler/"):-len(".mt")], read(version, name)) for name in modules(version)]
    lines = "".join(f"module {len(text)} {path}\n" for path, text in parts) + f"text {target} {len(runtime)} {MAIN}\n"
    r = subprocess.run([program], input=lines.encode() + runtime + b"".join(text for _, text in parts) + source,
                       capture_output=True, env={**os.environ, "MOTE_SECONDS": "60", "MOTE_MEGABYTES": "2000",
                                                 "MOTE_JSON": "0", "MOTE_CHECK_MEMORY": "0"})
    if r.returncode:
        return None, (r.stdout + r.stderr).decode(errors="replace")[:1500]
    return r.stdout, ""


def rebuild(older, version):
    """Builds a version with an older compiler, and once more with the result, which makes it independent of
    how the older one writes machine code."""
    first, problem = compiled(older, version)
    if first is None:
        return None, "the older compiler does not understand this source:\n" + problem
    second, problem = compiled(first, version)
    if second is None:
        return None, "the new compiler does not understand its own source:\n" + problem
    return second, ""


def checksum(data):
    return hashlib.sha256(data).hexdigest()


def stored(version):
    """The checksum of the stored compiler for each system."""
    sums = git("show", f"{version}:{SUMS}", check=False)
    if sums is not None:
        return {system: value for value, system in (line.split() for line in sums.decode().splitlines())}
    files = {system: git("show", f"{version}:bootstrap/{system}", check=False) for system in SYSTEMS}
    return {system: checksum(data) for system, data in files.items() if data is not None}


def differences(compiler, version):
    """The systems for which the stored compiler of a version is not what its source gives."""
    return [system for system, value in stored(version).items()
            if checksum(compiled(compiler, version, system)[0] or b"") != value]


def keep(data, system):
    """Puts a compiler where `make` looks for it."""
    path = ROOT / f"bootstrap/{system}-{checksum(data)}"
    path.write_bytes(data)
    path.chmod(0o755)


def stored_compiler(version):
    """The stored compiler of a version for this system: from bootstrap/, or from git, or made from the history."""
    value = stored(version)[TARGET]
    path = ROOT / f"bootstrap/{TARGET}-{value}"
    if path.exists() and checksum(path.read_bytes()) == value:
        return path.read_bytes()
    data = git("show", f"{version}:bootstrap/{TARGET}", check=False)
    if data is None:
        names = tags()
        first = first_with_file(names)
        data = read(names[first], f"bootstrap/{TARGET}")
        for name in [*names[first + 1:], version]:
            if checksum(data) == value:
                break
            data, problem = rebuild(data, name)
            if data is None:
                sys.exit(f"{name}: {problem}")
    if checksum(data) != value:
        sys.exit(f"{version}: its stored compiler cannot be made from the history")
    return data


def first_with_file(names):
    """The first version for which git has the compiler for this system."""
    for i, name in enumerate(names):
        if git("cat-file", "-e", f"{name}:bootstrap/{TARGET}", check=False) is not None:
            return i
    sys.exit("tags are missing. Try `git fetch --tags`.")


def store():
    lines = ""
    for system in SYSTEMS:
        data = (ROOT / f"build/for-{system}").read_bytes()
        keep(data, system)
        lines += f"{checksum(data)}  {system}\n"
    (ROOT / SUMS).write_text(lines)
    print(f"stored: commit {SUMS} with the source, and run `make upload` before you push")


def tags():
    names = git("tag", "--list", "bootstrap-*").decode().split()
    return sorted((n for n in names if re.fullmatch(r"bootstrap-\d+", n)), key=lambda n: int(n.split("-")[1]))


def check_commit():
    changed = git("diff", "--cached", "--name-only").decode().split()
    if not any(name.startswith("compiler/") or name in [RUNTIME, SUMS] for name in changed):
        return
    # The compiler of the last commit counts, and not the one that is being committed.
    new, problem = rebuild(stored_compiler("HEAD"), "")
    if new is None:
        sys.exit(f"""This commit would break the chain of compilers: {problem}
A new feature takes two commits. First teach the compiler the feature without using it in its own source, run
`make freeze` and commit that. Only then use it.""")
    if stored("") != stored("HEAD"):
        wrong = differences(new, "")
        if wrong:
            sys.exit(f"{SUMS}: the compiler for {' and '.join(wrong)} is not what the source in this commit gives. "
                     "Run `make freeze`, and commit bootstrap/, compiler/ and runtime/ together.")


def add_tag():
    names = tags()
    if names and stored(names[-1]) != stored("HEAD"):
        name = f"bootstrap-{int(names[-1].split('-')[1]) + 1}"
        git("tag", "-a", name, "-m", "A stored compiler, needed to build the next one. Do not delete.")
        print(f"tagged as {name}: run `make upload`, and then push it too, with `git push --follow-tags`")


def from_c(version):
    """The compiler that the C code of a version leads to."""
    place = pathlib.Path(folder.name, "from-c")
    place.mkdir()
    subprocess.run(["tar", "-x", "-C", place], input=git("archive", version), check=True)
    r = subprocess.run(["make", "trust"], cwd=place, capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"{version}: the C code does not lead to a compiler:\n{r.stderr[-1500:]}")
    return (place / "build/trusted").read_bytes()


def check_chain(start_with_c, may_lack_tag, keep_files):
    names = tags()
    if not names or names != [f"bootstrap-{i + 1}" for i in range(len(names))]:
        sys.exit(f"tags are missing, the ones here are: {names}. Try `git fetch --tags`.")
    first = first_with_file(names)
    if start_with_c:
        compiler = from_c(names[0])
        if compiler != read(names[0], f"bootstrap/{TARGET}"):
            sys.exit(f"{names[0]}: the C code gives a different compiler")
        print(f"{names[0]}: built from C, the same as the stored one")
    else:
        names = names[first:]
        compiler = read(names[0], f"bootstrap/{TARGET}")
    made_from = names[0]
    for older, name in zip(names, names[1:]):
        compiler, problem = rebuild(compiler, name)
        if compiler is None:
            sys.exit(f"{name}: {problem}")
        wrong = differences(compiler, name)
        if wrong:
            sys.exit(f"{name}: {' and '.join(wrong)} cannot be rebuilt from {older}")
        print(f"{name}: built with {older}, the same as the stored ones")
        made_from = name
    last = compiler
    compiler, problem = rebuild(compiler, "HEAD")
    if compiler is None:
        sys.exit(f"the last commit, built with {names[-1]}: {problem}")
    if stored("HEAD") != stored(names[-1]):
        wrong = differences(compiler, "HEAD")
        if wrong:
            sys.exit(f"the last commit: {' and '.join(wrong)} cannot be rebuilt from {names[-1]}")
        if not may_lack_tag:
            sys.exit("the last commit stores a compiler without a tag: run `python3 tests/chain.py tag`, "
                     "and push the tag")
        print("the last commit stores a new compiler, which needs a tag once it is merged")
        last, made_from = compiler, "HEAD"
    print("the last commit can be built from its history")
    if keep_files:
        for system in stored(made_from):
            keep(compiled(last, made_from, system)[0], system)
        print("the stored compilers are in bootstrap/")


what = sys.argv[1:]
if what == ["commit"]:
    check_commit()
elif what == ["tag"]:
    add_tag()
elif what == ["store"]:
    store()
elif set(what) <= {"--from-c", "--no-tag-yet", "--keep"}:
    check_chain("--from-c" in what, "--no-tag-yet" in what, "--keep" in what)
else:
    sys.exit(__doc__)
