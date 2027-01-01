"""Makes the files of a release in build/release/, one package for each system, and their checksums.

usage: python3 tools/package.py        (or `make package`, which tests first)

The same source gives the same bytes, so anyone can check a package that was downloaded. Only another version of
the compression library zlib may pack the same contents differently. Then compare the contents:
gunzip -c package.tar.gz | shasum -a 256
"""
import hashlib
import io
import pathlib
import struct
import subprocess
import sys
import tarfile
import zlib



def compress(data):
    """A gzip file. Python's own function writes a header that depends on the version of Python."""
    packer = zlib.compressobj(9, zlib.DEFLATED, -15)
    return b"\x1f\x8b\x08\0\0\0\0\0\x02\xff" + packer.compress(data) + packer.flush() + \
        struct.pack("<II", zlib.crc32(data), len(data))


ROOT = pathlib.Path(__file__).resolve().parent.parent
FILES = ["bin/mote", "runtime/runtime.mt", "runtime/start.mt", "docs/SYNTAX.md", "LICENSE", "NOTICE", "VERSION"]
FILES += sorted(str(p.relative_to(ROOT)) for p in (ROOT / "std").rglob("*.mt"))
version = (ROOT / "VERSION").read_text().strip()
sys.path.append(str(ROOT / "tests"))
from program import TARGET as target
if (ROOT / "build/mote-compiler").read_bytes() != (ROOT / f"bootstrap/{target}").read_bytes():
    sys.exit("bootstrap/ does not hold the current compiler: run `make freeze` and commit it first")
if subprocess.run(["git", "status", "--porcelain"], cwd=ROOT, capture_output=True, check=True).stdout:
    sys.exit("commit everything first, so that the packages belong to one commit")


def start_for(system):
    """The helper of `mote run`, made as in the Makefile."""
    source = (ROOT / "runtime/runtime.mt").read_bytes() + (ROOT / "runtime/start.mt").read_bytes()
    job = f"text {system} {len(source)} start\n".encode() + source
    return subprocess.run([ROOT / "build/mote-compiler"], input=job, capture_output=True, check=True).stdout


out = ROOT / "build/release"
out.mkdir(parents=True, exist_ok=True)
sums = ""
for system in "mac", "linux", "arm":
    folder = f"mote-{version}-" + ("linux-arm64" if system == "arm" else f"{system}-x86_64")
    contents = {name: (ROOT / name).read_bytes() for name in FILES}
    contents["lib/mote-compiler"] = (ROOT / "bootstrap" / system).read_bytes()
    contents["lib/mote-start"] = start_for(system)
    contents["examples/items.mt"] = (ROOT / "tests/run/items.mt").read_bytes()
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.USTAR_FORMAT) as tar:
        for name, data in sorted(contents.items()):
            info = tarfile.TarInfo(f"{folder}/{name}")
            info.size = len(data)
            info.mode = 0o755 if name in ("bin/mote", "lib/mote-compiler", "lib/mote-start") else 0o644
            tar.addfile(info, io.BytesIO(data))
    data = compress(raw.getvalue())
    (out / f"{folder}.tar.gz").write_bytes(data)
    sums += f"{hashlib.sha256(data).hexdigest()}  {folder}.tar.gz\n"
(out / f"mote-{version}-sha256.txt").write_text(sums)
print(sums, end="")
