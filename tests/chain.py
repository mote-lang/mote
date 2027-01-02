"""Makes sure that the compiler can always be rebuilt from its history, one stored version after the other.

A version of the compiler can be lost for ever if its source uses something that no earlier stored compiler
understands. Git keeps the chain: each version that `make freeze` stored in bootstrap/ has a tag, bootstrap-1,
bootstrap-2 and so on. The first is the last commit that still has the compiler in C.

usage: python3 tests/chain.py [--from-c] [--no-tag-yet]
                                         rebuilds every version with the one before it. --from-c starts from C,
                                         without believing any stored compiler. --no-tag-yet is for a pull
                                         request, which gets its tag when it is merged
       python3 tests/chain.py commit     checks what is about to be committed (.githooks/pre-commit)
       python3 tests/chain.py tag        gives the last commit a tag if it stored a compiler (post-commit)
"""
import os
import pathlib
import re
import subprocess
import sys
import tempfile

from program import TARGET

ROOT = pathlib.Path(__file__).resolve().parent.parent
MAIN, RUNTIME = "compiler/mote.mt", "runtime/runtime.mt"
STORED = ["bootstrap/mac", "bootstrap/linux", "bootstrap/arm"]      # the first versions have none for ARM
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


def differences(compiler, version):
    """The stored compilers of a version that are not what its source gives."""
    wrong = []
    for path in STORED:
        if git("cat-file", "-e", f"{version}:{path}", check=False) is None:
            continue
        made, _ = compiled(compiler, version, path.split("/")[1])
        if made != read(version, path):
            wrong.append(path)
    return wrong


def tags():
    names = git("tag", "--list", "bootstrap-*").decode().split()
    return sorted((n for n in names if re.fullmatch(r"bootstrap-\d+", n)), key=lambda n: int(n.split("-")[1]))


def stored_files(version):
    return [git("rev-parse", f"{version}:{path}", check=False) for path in STORED]


def check_commit():
    changed = git("diff", "--cached", "--name-only").decode().split()
    if not any(name.startswith("compiler/") or name in [RUNTIME, *STORED] for name in changed):
        return
    # The compiler of the last commit counts, and not the one that is being committed.
    new, problem = rebuild(read("HEAD", f"bootstrap/{TARGET}"), "")
    if new is None:
        sys.exit(f"""This commit would break the chain of compilers: {problem}
A new feature takes two commits. First teach the compiler the feature without using it in its own source, run
`make freeze` and commit that. Only then use it.""")
    if set(changed) & set(STORED):
        wrong = differences(new, "")
        if wrong:
            sys.exit(f"{' and '.join(wrong)}: not what the source in this commit gives. "
                     "Run `make freeze`, and commit bootstrap/, compiler/ and runtime/ together.")


def add_tag():
    names = tags()
    if names and stored_files(names[-1]) != stored_files("HEAD"):
        name = f"bootstrap-{int(names[-1].split('-')[1]) + 1}"
        git("tag", "-a", name, "-m", "A stored compiler, needed to build the next one. Do not delete.")
        print(f"tagged as {name}: push it too, with `git push --follow-tags`")


def from_c(version):
    """The compiler that the C code of a version leads to."""
    place = pathlib.Path(folder.name, "from-c")
    place.mkdir()
    subprocess.run(["tar", "-x", "-C", place], input=git("archive", version), check=True)
    r = subprocess.run(["make", "trust"], cwd=place, capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"{version}: the C code does not lead to a compiler:\n{r.stderr[-1500:]}")
    return (place / "build/trusted").read_bytes()


def check_chain(start_with_c, may_lack_tag):
    names = tags()
    if not names or names != [f"bootstrap-{i + 1}" for i in range(len(names))]:
        sys.exit(f"tags are missing, the ones here are: {names}. Try `git fetch --tags`.")
    if start_with_c:
        compiler = from_c(names[0])
        if compiler != read(names[0], f"bootstrap/{TARGET}"):
            sys.exit(f"{names[0]}: the C code gives a different compiler")
        print(f"{names[0]}: built from C, the same as the stored one")
    else:
        compiler = read(names[0], f"bootstrap/{TARGET}")
    for older, name in zip(names, names[1:]):
        compiler, problem = rebuild(compiler, name)
        if compiler is None:
            sys.exit(f"{name}: {problem}")
        wrong = differences(compiler, name)
        if wrong:
            sys.exit(f"{name}: {' and '.join(wrong)} cannot be rebuilt from {older}")
        print(f"{name}: built with {older}, the same as the stored ones")
    compiler, problem = rebuild(compiler, "HEAD")
    if compiler is None:
        sys.exit(f"the last commit, built with {names[-1]}: {problem}")
    if stored_files("HEAD") != stored_files(names[-1]):
        wrong = differences(compiler, "HEAD")
        if wrong:
            sys.exit(f"the last commit: {' and '.join(wrong)} cannot be rebuilt from {names[-1]}")
        if not may_lack_tag:
            sys.exit("the last commit stores a compiler without a tag: run `python3 tests/chain.py tag`, "
                     "and push the tag")
        print("the last commit stores a new compiler, which needs a tag once it is merged")
    print("the last commit can be built from its history")


what = sys.argv[1:]
if what == ["commit"]:
    check_commit()
elif what == ["tag"]:
    add_tag()
elif set(what) <= {"--from-c", "--no-tag-yet"}:
    check_chain("--from-c" in what, "--no-tag-yet" in what)
else:
    sys.exit(__doc__)
