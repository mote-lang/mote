"""Runs a program that was just compiled, for run.py and fuzz.py."""
import errno
import os
import pathlib
import platform
import subprocess
import sys
import time

# The name that the compiler has for this system.
TARGET = "mac" if sys.platform == "darwin" else "arm" if platform.machine() in ("aarch64", "arm64") else "linux"


def stored_name(system=TARGET):
    """The file with the stored compiler for a system. `make` downloads it."""
    sums = (pathlib.Path(__file__).resolve().parent.parent / "bootstrap/checksums.txt").read_text()
    return next(f"bootstrap/{name}-{sum}" for sum, name in (line.split() for line in sums.splitlines()) if name == system)


def run_program_file(path, data, env, timeout):
    """Writes the program to a file, and runs it with no input."""
    pathlib.Path(path).write_bytes(data)
    os.chmod(path, 0o755)
    for attempt in range(200):
        try:
            return subprocess.run([path], input=b"", capture_output=True, timeout=timeout, env=env)
        except OSError as e:
            # Linux does not start a file that is open for writing. Another thread may have started a process
            # while this one wrote the file, and that process has it open too, for a moment.
            if e.errno != errno.ETXTBSY or attempt == 199:
                raise
            time.sleep(0.01)
