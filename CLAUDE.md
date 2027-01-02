# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Mote is a simple, memory-safe programming language for servers and edge devices: small executables, little memory, fast
compiling. Code written by AI agents comes second. Java-like syntax, Rust-like ownership, no garbage collector. The compiler is written in Mote, compiles itself, and writes executables for macOS and Linux on x86-64, and for Linux on 64-bit ARM, directly,
with no C compiler, assembler, linker or system library. `arm` always means Linux on 64-bit ARM.

## Commands

```sh
make            # the stored compiler (downloaded once to bootstrap/) builds the compiler, which then rebuilds itself and must give the same bytes
make test       # run.py (compiler), command.py (bin/mote), reals.py (reading and printing doubles), network.py (std/http), package.py (a package, unpacked elsewhere), install.py (tools/install.sh, `mote upgrade`)
make fuzz       # damaged programs, compared with what the stored compiler makes
make linux      # build, test and fuzz on Linux in Docker
make arm        # the same on ARM, emulated, and compares damaged programs with those for Intel. Takes 7 minutes
make bench      # size, memory and speed against Rust, Go and C in Docker; update docs/MEASUREMENTS.md with what it prints
make chain      # rebuild every stored compiler from the git history
make history    # make the stored compilers from the git history, if they cannot be downloaded
make freeze     # test, then store the current compiler: its checksums go into bootstrap/checksums.txt
make upload     # add the stored compilers to the release `compilers` on GitHub, before pushing new checksums
make hooks      # once in each clone: turns on the git hooks

python3 tests/fuzz.py 2000 88     # rounds, and the seed that a failed run printed; saves to build/fuzz-failure.mt
bin/mote run|check|build [--json] file.mt [-o program]      # `-` reads the source from the input
bin/mote session                        # keeps files in memory and runs them: type `help`, or see docs/DESIGN.md
bin/mote outline compiler/typing.mt     # what a module offers, without the bodies
```

`run.py` has no filter. To try one test file, run `make` and then `bin/mote run tests/run/lists.mt`, or `bin/mote check`
for a file in `tests/bad` or `tests/syntax`, and compare with the marks in it:

| Folder | Must | Marks |
|---|---|---|
| `tests/run` | run | `//> text` for each printed line |
| `tests/stop` | stop while running | `//! code` on the line where it stops |
| `tests/modules/*/` | programs of several files; `bad` and `imports` are rejected | the same, in every file |
| `tests/bad`, `tests/syntax` | be rejected | `//! code` for each expected error, and no others; `//~ name` for a suggested name |

`run.py` also compiles the complete `java` examples in `docs/*.md` and `README.md`, so a change to the language can fail
there. A block with `...` in it counts as a sketch and is skipped.

## The bootstrap rule

The source in `compiler/` may only use what the stored compiler understands, whose checksums are in `bootstrap/checksums.txt`. So a language feature, a new built-in or a
new raw `$` operation takes **two commits**:

1. Teach the compiler the feature without using it in `compiler/` or `runtime/runtime.mt`. Run `make freeze`, and
   commit the source and `bootstrap/checksums.txt` together. Before a push, `make upload`: ask first, it publishes.
   Store a compiler only when the compiler's own source needs the feature.
2. Use it.

Runtime functions that the compiler asks for by name follow the same rule: the older compiler reads the new runtime.

The pre-commit hook refuses commits that break this. The post-commit hook tags each stored compiler `bootstrap-N`: never
delete these tags or the release `compilers`, and push the tags. `make` failing with errors inside `compiler/` usually means that this rule was
broken. The C compiler that everything started from is in `bootstrap-1` (`7ce64eb`), and
`python3 tests/chain.py --from-c` rebuilds everything from it.

## Architecture

`bin/mote` (shell) does everything with files, because Mote programs can only read standard input and write standard
output. It sends the compiler one job line, then the runtime's source, then the program. The compiler writes an executable
or a list of errors. For imports, it first asks the compiler which files are missing, until none are. The protocol is at
the top of `compiler/mote.mt`. `mote run` writes no file: it pipes the program into `build/mote-start`, which is made from
`runtime/start.mt` and becomes that program.

**`compiler/`** is a Mote program of several modules. `mote.mt` reads the job and calls the others. Every other `.mt` file in
the folder is given to the compiler, in the order of the paths: the Makefile and `tests/chain.py` must agree on that.

- **`lexer`, `parser`:** make one tree from the runtime, the program and the modules, in that order. A position (`at`)
  holds the file, line and column. The runtime and the program are both file 0. The tree is in `syntax`, errors and positions in `messages`, types in `typing`.
- **`check/`:** `checker` holds what is known, `expressions` and `program` do the checking. Finds declared names only through `lookUp`, which knows the file and its imports. Then types, ownership, borrowing and contracts. Fills `expr_type` and `expr_to`, which the generator reads. `instances` copies each function with a `<T>` or a function parameter in the tree, once for each type and function it is used with, so the generator sees only ordinary functions.
- **`native/emit`, `evaluate`, `units`:** turn each function into a list of `Ins` operations on `Cell`s, which are places in the frame.
  `owned` tracks the values that must be freed. Functions are "units", and only those that are reached are made, including
  the ones that drop or copy a type.
- **`native/machine`, `x86`, `arm64`, `executable`:** choose registers, encode the instructions for each processor, and write the Mach-O or ELF file. A new `Op` needs code in both `x86` and `arm64`.

The checker and the generator must visit expressions in the same order, or ownership is wrong at run time.

**`runtime/runtime.mt`** has memory, text, lists, maps, numbers, input, output and limits. It is the only place that can
use raw memory: the lexer accepts names that start with `$` only there, and that is the whole safety barrier. The memory
layouts at its top must match `sizeOf`, `caseSpot` and `nativePlace` in the compiler.

**`std/`** is the library that programs import, `std/strings`, `std/lists` and `std/http`, in ordinary Mote. Only its files may call the
built-in functions in `libraryMarks`, which reach the network, and the runtime asks `$allowed` first. `bin/mote` takes these files from
here and never from the program's folder. A new function there also goes into `compiler/library.mt`, which lets
errors point to it, and into section 19 of `docs/SYNTAX.md`. `run.py` checks that the three agree.

Most built-in functions need no code of their own in the generator. `nativeBuiltin` calls the runtime function of the same
name with a `$` (`split` calls `$split`), and passes the line number if that has one more parameter. A new one of this kind
needs an entry in `builtinMarks`, its types in `checkBuiltin` or `checkTextCall`, the function in the runtime, and a row in `docs/SYNTAX.md`.

## Writing Mote

- A variable cannot have the name of a module that its file imports, so new modules need names that are not used as variables.
- `docs/FOR_AGENTS.md` is a short guide to writing programs, also for agents in other projects. Keep it true when the language or `std/` changes.
- `docs/SYNTAX.md` is the reference. Section 2 shows the language on one page. There are no constants, globals, methods or
  `null`.
- In the compiler, `error [still-lent]` mostly comes from a call with `mut ref n` inside the arguments of another call with
  `mut ref n`. Give the inner value a name first.
- Errors have a fixed code. Text from the source may only go in the fields for quoted text, never in `message` or `fix`, so
  that hostile code cannot speak as the compiler.
- Wrong machine code just runs, and no second compiler checks it. After a change to the generator or the runtime, also run
  `make fuzz`, `make linux` and `make arm`.
- System calls have a number of their own on each system: `$number(mac, linux, arm)` in the runtime chooses.

## Documents

`docs/STEP0.md` has the test with AIs and its results, and `tests/ai/` its programs, which use up the limits of a Claude
subscription: only start them when asked. `docs/DESIGN.md` holds the decisions, `docs/ROADMAP.md` what is next and undecided, `docs/COMPILER.md` compiler notes and
the steps of a release, and `docs/BUILDING.md` how to build. Documents and comments use plain, simple English.
