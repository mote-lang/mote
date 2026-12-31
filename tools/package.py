"""Makes the files of a release in build/release/, one package for each system, and their checksums.

usage: python3 tools/package.py        (or `make package`, which tests first)

The same source always gives the same bytes, so anyone can check a package that was downloaded.
"""
import gzip
import hashlib
import io
import pathlib
import subprocess
import sys
import tarfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
FILES = ["bin/mote", "runtime/runtime.mt", "docs/SYNTAX.md", "LICENSE", "NOTICE", "VERSION"]
version = (ROOT / "VERSION").read_text().strip()
target = "mac" if sys.platform == "darwin" else "linux"
if (ROOT / "build/mote-compiler").read_bytes() != (ROOT / f"bootstrap/{target}").read_bytes():
    sys.exit("bootstrap/ does not hold the current compiler: run `make freeze` and commit it first")
if subprocess.run(["git", "status", "--porcelain"], cwd=ROOT, capture_output=True, check=True).stdout:
    sys.exit("commit everything first, so that the packages belong to one commit")

out = ROOT / "build/release"
out.mkdir(parents=True, exist_ok=True)
sums = ""
for system in "mac", "linux":
    folder = f"mote-{version}-{system}-x86_64"
    contents = {name: (ROOT / name).read_bytes() for name in FILES}
    contents["lib/mote-compiler"] = (ROOT / "bootstrap" / system).read_bytes()
    contents["examples/items.mt"] = (ROOT / "tests/run/items.mt").read_bytes()
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.USTAR_FORMAT) as tar:
        for name, data in sorted(contents.items()):
            info = tarfile.TarInfo(f"{folder}/{name}")
            info.size = len(data)
            info.mode = 0o755 if name in ("bin/mote", "lib/mote-compiler") else 0o644
            tar.addfile(info, io.BytesIO(data))
    data = gzip.compress(raw.getvalue(), mtime=0)
    (out / f"{folder}.tar.gz").write_bytes(data)
    sums += f"{hashlib.sha256(data).hexdigest()}  {folder}.tar.gz\n"
(out / f"mote-{version}-sha256.txt").write_text(sums)
print(sums, end="")
