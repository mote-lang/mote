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

The [releases page](https://github.com/mote-lang/mote/releases) has a package for each system. It needs nothing else.
For Linux, write `linux` instead of `mac`. From the next release on, there is also a package `linux-arm64`:

```sh
curl -LO https://github.com/mote-lang/mote/releases/download/v0.4.0/mote-0.4.0-mac-x86_64.tar.gz
tar -xzf mote-0.4.0-mac-x86_64.tar.gz
mote-0.4.0-mac-x86_64/bin/mote run mote-0.4.0-mac-x86_64/examples/items.mt
```

To type only `mote`, add the folder `bin` to your `PATH`, or link to `bin/mote` from a folder that is in it. Keep the
rest of the package where it is, because `bin/mote` uses it.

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

The compiler is written in Mote, so an older Mote compiler has to build it. The repository contains one for each
system, in `bootstrap/`:

```
bootstrap/mac  builds  compiler/  ->  first
first          builds  compiler/  ->  second
second         builds  compiler/  ->  third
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

**To build with a downloaded release** instead of the file in `bootstrap/`, say where its compiler is. This works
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

**A new feature takes two commits**, because the compiler in `bootstrap/` has to understand the source:

1. Teach the compiler the feature, without using it in the compiler's own source. Run `make freeze`, which stores the
   new compiler in `bootstrap/`, and commit everything together.
2. From then on, the compiler's source may use the feature. This has to be a second pull request, because the first
   one may be merged as a single commit.

Whoever merges a pull request that changes `bootstrap/` runs `python3 tests/chain.py tag` on `main` and pushes the
tag. Until then the check on `main` fails, so that it is not forgotten.

## 4. Build from C

The files in `bootstrap/` are compiled programs, which nobody can read. You do not have to trust them. The first
compiler was written in C, and the git history still has it. This builds that one, and then every stored compiler with
the one before it, and compares each with the stored file:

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
| Errors in files of `compiler/` during `make` | The source uses something that the older compiler does not understand. Use the file in `bootstrap/` of the same commit |
| `the compiler does not reproduce itself` | A mistake in a change to the compiler: it compiles itself wrongly |
| `tags are missing` | Run `git fetch --tags` |
