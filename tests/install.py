"""Tests tools/install.sh and `mote upgrade`. A folder takes the place of GitHub, so this needs no network.

usage: python3 tests/install.py [build/release]     (without a folder, it packs the compiler that was just built)
"""
import hashlib
import io
import os
import pathlib
import shutil
import subprocess
import sys
import tarfile
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.append(str(ROOT / "tests"))
from program import TARGET

failures = 0
VERSION = (ROOT / "VERSION").read_text().strip()
SYSTEM = {"mac": "mac-x86_64", "linux": "linux-x86_64", "arm": "linux-arm64"}[TARGET]


def check(name, good, detail=""):
    global failures
    if not good:
        failures += 1
        print(f"FAIL {name}: {detail}")


with tempfile.TemporaryDirectory() as folder:
    folder = pathlib.Path(folder).resolve()
    if len(sys.argv) > 1:
        made = pathlib.Path(sys.argv[1]).resolve()
    else:
        made = folder / "made"
        made.mkdir()
        subprocess.run([sys.executable, ROOT / "tools/package.py", "--try", made], check=True)
    package = (made / f"mote-{VERSION}-{SYSTEM}.tar.gz").read_bytes()
    script = (made / "install.sh").read_text()
    store = folder / "store"

    def publish(version, lose="", wrong_sum=False):
        """Puts a release into the store, with the same contents and another version, and makes it the latest."""
        data = io.BytesIO()
        with tarfile.open(fileobj=io.BytesIO(package)) as old, tarfile.open(fileobj=data, mode="w:gz") as new:
            for item in old:
                content = old.extractfile(item).read()
                if item.name.endswith("/VERSION"):
                    content = version.encode() + b"\n"
                item.name = item.name.replace(VERSION, version, 1)
                item.size = len(content)
                if not lose or lose not in item.name:
                    new.addfile(item, io.BytesIO(content))
        data = data.getvalue()
        text = script.replace(VERSION, version)
        if not wrong_sum:
            text = text.replace(hashlib.sha256(package).hexdigest(), hashlib.sha256(data).hexdigest())
        for place in store / f"download/v{version}", store / "latest/download":
            place.mkdir(parents=True, exist_ok=True)
            (place / "install.sh").write_text(text)
            (place / f"mote-{version}-{SYSTEM}.tar.gz").write_bytes(data)

    home = folder / "a home"
    home.mkdir()
    clean = {k: v for k, v in os.environ.items() if not k.startswith("MOTE_")}
    clean |= {"HOME": str(home), "MOTE_STORE": store.as_uri()}
    link = home / ".local/bin/mote"

    def install(shell="bash", **env):
        """What the command in the README does."""
        r = subprocess.run([shell, "-c", f'curl -fsSL "$MOTE_STORE/latest/download/install.sh" | {shell}'],
                           capture_output=True, text=True, timeout=120, env={**clean, **env})
        return r.returncode, r.stdout, r.stderr

    def mote(*args, command=link):
        r = subprocess.run([command, *args], capture_output=True, text=True, timeout=120, env=clean, stdin=subprocess.DEVNULL)
        return r.returncode, r.stdout, r.stderr

    def expect(name, version, versions):
        """`version` is in use, and only `versions` are kept."""
        r = mote("version")
        there = sorted(p.name for p in (home / ".mote/versions").iterdir())
        wanted = sorted(f"mote-{v}-{SYSTEM}" for v in versions)
        bins = [p.name for p in link.parent.iterdir()]
        check(name, r == (0, f"mote {version}\n", "") and there == wanted and bins == ["mote"], (r, there, bins))

    # The release exactly as it was made.
    for place in store / f"download/v{VERSION}", store / "latest/download":
        shutil.copytree(made, place)
    for part in 0.3, 0.6, 0.9, 0.999:
        r = subprocess.run(["sh"], input=script[:int(len(script) * part)], capture_output=True, text=True, env=clean)
        check("only a part of the script arrives", not any(home.iterdir()), (part, r))
    r = install()
    check("install", r[0] == 0 and r[2] == "" and f'export PATH="{link.parent}:$PATH"' in r[1], r)
    expect("after installing", VERSION, [VERSION])
    r = mote("run", home / f".mote/versions/mote-{VERSION}-{SYSTEM}/examples/items.mt")
    check("run", r[0] == 0 and r[1].startswith("1700\n"), r)
    r = install("sh", PATH=f"{link.parent}:{os.environ['PATH']}")
    check("install again", r == (0, f"Mote {VERSION} is installed already.\n", ""), r)

    publish("99.0.0")
    r = mote("upgrade")
    check("upgrade", r[0] == 0 and r[2] == "", r)
    expect("after upgrading", "99.0.0", [VERSION, "99.0.0"])
    r = mote("upgrade")
    check("nothing to upgrade", r[0] == 0 and "installed already" in r[1] and "Downloading" not in r[1], r)
    publish("99.1.0")
    r = install("sh")
    check("upgrade with the installer", r[0] == 0, r)
    expect("the oldest is removed", "99.1.0", ["99.0.0", "99.1.0"])
    r = mote("upgrade", "99.0.0")
    check("go back", r[0] == 0 and "Downloading" not in r[1], r)
    expect("after going back", "99.0.0", ["99.0.0", "99.1.0"])

    publish("99.2.0", wrong_sum=True)
    r = mote("upgrade")
    check("a wrong checksum", r[0] == 4 and "checksum" in r[2], r)
    expect("after a wrong checksum", "99.0.0", ["99.0.0", "99.1.0"])
    publish("99.3.0", lose="lib/mote-start")
    r = mote("upgrade")
    check("a version that does not work", r[0] == 4 and "does not work" in r[2], r)
    expect("after one that does not work", "99.0.0", ["99.0.0", "99.1.0"])
    r = mote("upgrade", "98.0.0")
    check("no such version", r[0] == 4 and "98.0.0" in r[2], r)
    for wrong in ["../1"], ["v1"], ["1", "2"], [""]:
        r = mote("upgrade", *wrong)
        check(f"upgrade {wrong}", r[0] == 4, r)

    shutil.rmtree(home / f".mote/versions/mote-99.0.0-{SYSTEM}/std")
    r = mote("upgrade", "99.0.0")
    check("repair a damaged version", r[0] == 0 and mote("outline", "std/strings")[0] == 0, r)
    expect("after the repair", "99.0.0", ["99.0.0", "99.1.0"])

    # Other folders, and a `mote` of somebody else.
    publish("99.4.0")
    other = {"MOTE_HOME": str(folder / "opt"), "MOTE_BIN": str(folder / "opt bin")}
    r = install(**other)
    check("other folders", r[0] == 0 and mote("version", command=folder / "opt bin/mote")[1] == "mote 99.4.0\n", r)
    publish("99.5.0")
    r = mote("upgrade", command=folder / "opt bin/mote")
    check("upgrade in other folders", r[0] == 0 and mote("version", command=folder / "opt bin/mote")[1] == "mote 99.5.0\n", r)
    expect("the first folders stay", "99.0.0", ["99.0.0", "99.1.0"])
    for kind in "file", "link":
        place = folder / kind
        place.mkdir()
        if kind == "file":
            (place / "mote").write_text("mine")
        else:
            (place / "mote").symlink_to(ROOT / "bin/mote")
        r = install(MOTE_HOME=str(folder / "unused"), MOTE_BIN=str(place))
        kept = (place / "mote").read_bytes() == (b"mine" if kind == "file" else (ROOT / "bin/mote").read_bytes())
        check(f"a {kind} of somebody else", r[0] == 1 and "not from this installer" in r[2] and kept, r)
    r = mote("upgrade", command=ROOT / "bin/mote")
    check("upgrade a copy that was not installed", r[0] == 4 and "not installed with install.sh" in r[2], r)

print("the installer: " + (f"{failures} failed" if failures else "passed"))
sys.exit(1 if failures else 0)
