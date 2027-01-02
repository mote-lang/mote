# Mote: getting and building the compiler

To only use Mote, download it. To change it or to have the newest version, build it from source.

| You want | Go to |
|---|---|
| To run Mote programs | [Download a release](#1-download-a-release) |
| The latest source code | [Build from source](#2-build-from-source) |
| To change the compiler | [Change the compiler](#3-change-the-compiler) |
| To trust no compiled file | [Build from C](#4-build-from-c) |

Mote runs on macOS with a 64-bit Intel processor, and on Linux with 64-bit Intel or ARM. Macs with Apple's own processors can run
the version for Intel with Rosetta, but this was not tried.

## 1. Download a release

**From version 0.5.0 on**, one command installs Mote on macOS and Linux. `sh` does the same where there is no `bash`:

```sh
curl -fsSL https://github.com/mote-lang/mote/releases/latest/download/install.sh | bash
mote upgrade            # later: changes to the newest version
mote upgrade 0.5.0      # or to one that you name, also an older one
```

It needs no administrator. The versions are in `~/.mote`, and `~/.local/bin/mote` is a link to the one in use. `MOTE_HOME` and
`MOTE_BIN` name other folders. It compares the package with its checksum and tries the new version before it changes the link.
The version before stays, and older ones are removed. Mote never looks for a new version by itself. To remove Mote,
delete `~/.mote` and `~/.local/bin/mote`.

### Without the installer

The [releases page](https://github.com/mote-lang/mote/releases) has a package for each system. It needs nothing else.
For Linux, write `linux` instead of `mac`. From the next release on, there is also a package `linux-arm64`:

```sh
curl -LO https://github.com/mote-lang/mote/releases/download/v0.4.0/mote-0.4.0-mac-x86_64.tar.gz
tar -xzf mote-0.4.0-mac-x86_64.tar.gz
mote-0.4.0-mac-x86_64/bin/mote run mote-0.4.0-mac-x86_64/examples/items.mt
```

To type only `mote`, add the folder `bin` to your `PATH`, or link to `bin/mote` from a folder that is in it. Keep the
rest of the package where it is, because `bin/mote` uses it. The library that programs import is in its folder `std`.

To update such a copy, unpack the new version next to the old one and change the link or the `PATH`. Do not unpack it over the old one,
and do not mix files of two versions: the compiler and the library belong together.

macOS may refuse a package that a browser downloaded, because it is not signed by Apple. `curl` avoids that.

## 2. Build from source

You need `git` and `make`. On a Mac, `xcode-select --install` installs both. **No C compiler is used.**

```sh
git clone https://github.com/mote-lang/mote.git
cd mote
make
bin/mote run tests/run/items.mt
```

`make` takes a few seconds and creates `build/mote-compiler`, and `build/mote-start`, which starts programs without a file. `bin/mote` finds both there.

The compiler is written in Mote, so an older Mote compiler has to build it. The first `make` downloads the one for your
system from GitHub, about 600 KB, and keeps it in `bootstrap/`. `bootstrap/checksums.txt` says what it must be, and any
other file is refused. Later builds need no internet, until the source asks for a newer one.

```
the stored compiler  builds  compiler/  ->  first
first                builds  compiler/  ->  second
second               builds  compiler/  ->  third
```

`second` and `third` must be the same, byte for byte. Then `second` becomes `build/mote-compiler`.

**To update** to the latest source later:

```sh
git pull
make
```

**To build a certain version**, check out its tag. `git tag` lists them, and `COMPILER.md` says what each one adds:

```sh
git checkout v0.4.0
make
```

**To build without the download**, `make history` makes the same file from the git history. It needs Python 3 and the
full history with its tags, but no internet.

**To build with a downloaded release** instead of the stored compiler, say where its compiler is. This works
unless the source already uses something newer than that release:

```sh
make -B OLDER=../mote-0.4.0-mac-x86_64/lib/mote-compiler
```

## 3. Change the compiler

This also needs Python 3, for the tests. Run `make hooks` once: git then checks each commit, as section 5 of
`COMPILER.md` explains.

1. Change the files in `compiler/`, or `runtime/runtime.mt` for what programs use while they run.
2. `make` builds the compiler with your change, and `make test` tests it.
3. `make fuzz` tries thousands of damaged programs. `make linux` tests on Linux, and needs Docker.
4. Commit, and open a pull request. GitHub builds and tests it on Linux and on two versions of macOS, and checks
   that the compiler can still be built from its history.

**A new feature takes two commits**, because the stored compiler has to understand the source:

1. Teach the compiler the feature, without using it in the compiler's own source. Run `make freeze`, which puts the
   checksums of the new compiler into `bootstrap/checksums.txt`, and commit everything together. Then run `make upload`
   before you push, or nobody else can build it. This needs `gh` and the right to write to the repository. In a pull
   request without that right, ask for it: anyone can make the same files from your source.
2. From then on, the compiler's source may use the feature. This has to be a second pull request, because the first
   one may be merged as a single commit.

Whoever merges a pull request that changes `bootstrap/checksums.txt` runs `python3 tests/chain.py tag` on `main` and pushes the
tag. Until then the check on `main` fails, so that it is not forgotten.

## 4. Build from C

The stored compilers are compiled programs, which nobody can read. You do not have to trust them. The first
compiler was written in C, and the git history still has it. This builds that one, and then every stored compiler with
the one before it, and compares each with what was stored:

```sh
python3 tests/chain.py --from-c
```

It needs a C compiler, Python 3 and the full history with its tags, so use `git clone` and not a downloaded zip file. It
takes about a minute.

## If something goes wrong

| Message | Reason |
|---|---|
| `the compiler has not been built: run make` | Run `make` in the folder of the repository first |
| `cannot execute binary file`, `Exec format error` or `Bad CPU type` | The program or the package is for another system or processor |
| Errors in files of `compiler/` during `make` | The source uses something that the older compiler does not understand. Run `make` without `OLDER` |
| `It cannot be downloaded` | There is no internet, or nobody ran `make upload`. Run `make history` |
| `The downloaded compiler is not the one in bootstrap/checksums.txt` | The file was damaged or changed. It is not used. Try again, or run `make history` |
| `the compiler does not reproduce itself` | A mistake in a change to the compiler: it compiles itself wrongly |
| `tags are missing` | Run `git fetch --tags` |
