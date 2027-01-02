# Mote: the compiler

Written 2026-12-30, updated 2026-12-31. The compiler is written in Mote and compiles itself. This document is for whoever writes the
compiler. `SYNTAX.md` describes the language it accepts, and `ROADMAP.md` the steps mentioned here.

## 1. How it works

```
runtime, program -> lexer -> parser -> tree -> checker -> typed tree -> operations -> executable file
                                                 |
                                                 +--> errors, for people and for machines
```

The compiler writes the machine code and the executable file itself. It needs no C compiler, assembler,
linker or system library. It makes files for macOS and Linux on 64-bit Intel, and for Linux on 64-bit ARM. Each system can make them for all three.

**What exists:**

| Path | Holds |
|---|---|
| `compiler/mote.mt` | where the compiler starts. It reads standard input and writes an executable file or errors, as its first lines explain |
| `compiler/lexer.mt`, `parser.mt` | from text to tokens, and from tokens to the tree in `syntax.mt` |
| `compiler/messages.mt`, `typing.mt` | errors and positions, and the table of types |
| `compiler/check/` | names, ownership, borrowing and contracts |
| `compiler/native/` | machine code and executable files. `x86.mt` and `arm64.mt` write the instructions, and everything before them is the same for both |
| `runtime/runtime.mt` | the runtime in Mote: memory, text, lists, maps, numbers, input, output and limits. The compiler reads it before every program |
| `runtime/start.mt` | the helper `mote-start`, which starts a program without a file. It is compiled as a part of the runtime |
| `std/` | the library that programs can import, in ordinary Mote |
| `bootstrap/checksums.txt` | the checksums of the stored compilers, which build the next one. The files are in the release `compilers` on GitHub, and `make` puts them next to it |
| `bin/mote` | the command that connects the compiler and the program |
| `tests/` | see the top of `run.py` |

| Command | Does |
|---|---|
| `make` | builds the compiler with the stored one, which it downloads once, then twice with itself, and checks that it reproduces itself |
| `make test` | runs the tests, which include the complete examples in the documents |
| `make linux` | builds and tests on Linux, in a Docker container |
| `make arm` | the same on ARM, emulated if it must be. It also runs damaged programs for both processors, which must do the same |
| `make fuzz` | feeds the compiler damaged programs, runs the ones that it accepts, and compares them with what the stored compiler makes |
| `make chain` | rebuilds every stored compiler with the one before it, from the git history |
| `make history` | makes the stored compilers from the git history, for when they cannot be downloaded |
| `make hooks` | lets git check each commit, as section 5 says. Run it once in a new copy of the repository |
| `make freeze` | tests the current compiler, and stores it: its checksums go into `bootstrap/checksums.txt` |
| `make upload` | adds the stored compilers to the release on GitHub. Run it before you push new checksums |

## 2. Errors

Errors are the main thing an agent reads, so they are part of the design and not an afterthought.
Each one should have:

- a fixed code for the rule that was broken
- the file, line and column
- what is wrong, in one sentence
- the related place, such as where a value was moved
- a suggested fix, only when the compiler is sure of it
- for an unknown name, the most similar one that exists. It has its own field, `similar`, because a name
  is text from the source

Text copied from the source or a library must be in its own field, marked as quoted. Otherwise a
hostile comment or name could pass as a message from the compiler.

They should be available both as text and in a machine-readable format such as JSON. Failures at run
time should use the same format.

The compiler reports at most 50 errors, and one for each place. Looking for similar names has a fixed
budget: without one, a hostile program of 1 MB kept the compiler busy for 30 seconds.

## 3. Where the compiler came from

The first compiler was written in C. It compiled the first one written in Mote, and four more steps led to one
that makes executable files itself. On 2026-12-31 the C was deleted: that compiler, its runtime, the C output
and the steps in between.

**Commit `7ce64eb` is the last one that has them.** There, `make trust` builds the compiler from the C on a Mac
or on Linux, and arrives at exactly the bytes of the stored one. So the stored compilers do not
have to be believed: from that commit on, each one can be rebuilt with the one before it.

## 4. Notes on checking and generating code

- **The checker and generator must visit expressions in the same order.** The checker's idea of
  what has been moved is only true if the generated code evaluates things in that order.
- **A value moved on only one branch must still be freed exactly once.** One simple way
  is to set a moved variable to zero, because freeing zero does nothing.
- **A call's `mut ref` borrow starts after its arguments are worked out.** Later arguments may read
  the borrowed value but not change or move it, so an address taken early stays valid.
- **Freeing deeply nested data must not exhaust the stack.** A long chain of enum values is enough to
  do it if each one frees the next by recursion.
- **The compiler needs no permissions of its own.** It reads source from standard input and writes to standard
  output. For a program of several files, it prints the paths that it still needs, and `bin/mote` sends those files.

### Machine code

- **Only the runtime can touch raw memory.** Its operations have names that start with `$`, which the lexer
  accepts only in the runtime. An ordinary program cannot write such a name, and that is the only barrier.
- **Wrong machine code just runs**, and no other compiler looks at it. While there was a C output, about 1,300
  accepted programs did exactly the same both ways. Now `make fuzz` can only compare with the compiler in
  `bootstrap/`. That finds new mistakes, but not ones that both have.
- **It is not optimised much.** Up to five much-used values of a function are kept in registers. A test with
  calls, lists and maps took about twice as long as through `cc -O2`.
- **Jumps are written in their long form first**, and `shorten` in `executable.mt` makes them shorter once a function is
  complete. So the distance between two places is not known while instructions are written: use a label, and never count bytes.
- **Addresses of texts and globals are filled in at the end**, from `data_fixes`. On Linux the texts start inside a page,
  right after the code. Each text also holds its own address, which has to be moved with it.
- **The files are static**, at fixed addresses, and call the system directly. Apple does not promise that
  such calls stay the same between versions of macOS. Linux does.

## 5. Rules for self-hosting

`make` and `make freeze` automate these:

- **A feature takes two steps.** First teach the compiler the feature without using it. Only the
  next generation may use it in the compiler's source.
- **A generation must reproduce itself.** The new compiler builds itself twice, and the two outputs
  must be identical. This does not catch a bug that reproduces faithfully, so the tests must pass
  too.
- **Freeze a version before using its new feature.** `make` fails if the compiler's source uses something that the
  stored compiler does not understand. Then run `make freeze` on the version before it.
- **Commit `bootstrap/checksums.txt` together with the source that it was made from.** Then anyone can check it: the
  compiler before it builds that source, the result builds it again, and that must give the same bytes.

**Git guards this.** A version is lost for ever if its source uses something that no earlier stored compiler
understands. `tests/chain.py` prevents that, and `make hooks` turns it on:

- **Before a commit** that changes the compiler, the runtime or the checksums, the compiler of the commit before
  it builds the new source. If it cannot, or if the checksums are of something else, the commit is refused. So a
  feature cannot be taught and used in one commit.
- **After a commit** that stores a compiler, it gets a tag: `bootstrap-1`, `bootstrap-2` and so on. A tag keeps
  its commit when branches are squashed or deleted. **Never delete these tags.**
- `make chain` rebuilds them all in order. `python3 tests/chain.py --from-c` starts from the C code in
  `bootstrap-1` instead, and needs a C compiler. Git can skip the hooks, but this still finds the damage.

Tags have to be pushed too. `make hooks` makes `git push` take them along.

**Git holds only checksums of the compilers**, so that it does not grow with each one. Up to `bootstrap-5` it holds the
files. The others are in one release with the name `compilers`, and each file has its checksum in its name, so that none is
ever replaced. **Never delete that release.** If it is lost, `make history` makes the files again, because the same source
gives the same bytes. Store a compiler only when the compiler's own source needs a new feature.

### Versions and releases

A version has a tag such as `v0.4.0`. `git checkout v0.4.0 && make` builds exactly that version.

| Version | Commit | What is new | `make` needs |
|---|---|---|---|
| 0.1.0 | `c96524b` | the first compiler in Mote that is complete, and the `mote` command | a C compiler |
| 0.2.0 | `7ce64eb` | makes executable files itself, for macOS and Linux | nothing else |
| 0.3.0 | `33c873f` | no C | nothing else |
| 0.4.0 | its tag | Apache 2.0 licence, packages to download, and git guards the chain | nothing else |
| 0.5.0 | its tag | programs of several files, `std/strings`, `std/lists` and `std/http`, functions for any type, operators for bits, `mote run` without a disk, `mote session`, `mote outline`, Linux on ARM, and an installer with `mote upgrade` | nothing else |
| 0.5.1 | its tag | a guide for AI coding agents, and `mote guide`, which prints it | nothing else |

To release one:

1. Change `VERSION`, this table, and the version in the download commands of `BUILDING.md`.
2. Run `make freeze`, commit, run `make upload`, and push. If the compiler and the runtime did not change, only commit and push. Wait until the tests on GitHub pass.
3. `git tag -a v0.6.0 -m "Mote 0.6.0"`, then `git push origin v0.6.0`.

GitHub then tests again, makes the packages and publishes the release (`.github/workflows/release.yml`). The same
source gives the same package, so `make package` can check what was published: see the top of `tools/package.py`.

The library in `std/` is in every package, as source. It has no version or download of its own, because the compiler knows its
names (`compiler/library.mt`) and the built-in functions that it needs. `std/` holds only what comes with Mote, never
libraries of others. `make test` packs the current compiler, unpacks it elsewhere and uses it: see `tests/package.py`.

`tools/install.sh` is the installer. `make package` writes the version and the checksums into a copy, which is a file of the
release, so each installer installs one version. `mote upgrade` downloads the newest one and runs it. The release `compilers`
must never be the latest one on GitHub, because both take what `releases/latest` gives.

In 0.4.0 only the contents are the same, because two bytes at the start of the file depended on the version of Python.

## 6. Where the waiting time goes

Measured on 2026-12-30 with small programs, on a 64-bit Intel Mac:

| Stage | Time |
|---|---|
| The prototype's compiler, producing assembly | 12 ms |
| Assembling that output | 57 ms |
| Linking | 77 ms |
| **First run of a newly built program** | **288 ms** |
| Running the same program again | 11 ms |
| For comparison: compiling a small C file | 63 ms |
| For comparison: compiling 900 lines of C, unoptimised / optimised | 130 / 277 ms |

Now that there is no assembler, linker or C compiler, `bin/mote run` took 630 ms for a new small program
and 60 ms for one that was run before (one measurement each, 2026-12-31).

Most of the wait was the first run of a new file, probably because macOS checks it. **Since 2027-01-01 `bin/mote run` makes no file**,
and starts the program from memory. From the start of `bin/mote` to the end of the program, the middle of 5 to 15 measurements:

| | A small program | 1,000 functions |
|---|---|---|
| macOS, `mote build` and the first run of the file | 366 ms | 605 ms |
| macOS, `mote run` | 78 ms | 298 ms |
| Linux in Docker, `mote run` | 69 ms | 290 ms |
