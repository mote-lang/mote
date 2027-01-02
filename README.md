# Mote

[![test](https://github.com/mote-lang/mote/actions/workflows/test.yml/badge.svg)](https://github.com/mote-lang/mote/actions/workflows/test.yml)

A simple, memory-safe programming language for servers and edge devices. It aims for small programs that need little memory
and compile fast, without a garbage collector. It is also meant for code written by AI agents.

**Status: early, but it works.** The compiler is written in Mote and compiles itself. Programs can
have several files, print, read their input, and be a small web server. **Files, tasks and connecting to other servers are still missing**. In a [first small test](docs/STEP0.md), AIs
wrote correct Mote from its description alone, but needed more tokens than for Rust. Whether Mote really helps them is still open.

```java
long total(ref List<Item> items) {      // borrows the list, to read it
    mut long sum = 0;
    for (ref Item item : items) {
        sum += item.cents * item.count; // overflow stops the program
    }
    return sum;
}
```

## Where to start

| To find out | Read |
|---|---|
| Why Mote might be worth building, and the concerns | [Mote for agentic AI](docs/AGENTIC_AI.md) |
| How programs are written | [Syntax](docs/SYNTAX.md). Section 2 shows the language on one page |
| How an AI coding agent should write Mote | [For agents](docs/FOR_AGENTS.md), a short guide to give to it. `mote guide` prints it |
| Why the language is the way it is | [Design](docs/DESIGN.md) |
| What happens next, and what is undecided | [Roadmap](docs/ROADMAP.md) |
| How small and fast it is, next to Rust, Go and C | [Measurements](docs/MEASUREMENTS.md) |
| How the idea will be tested with AIs | [Step 0](docs/STEP0.md) |
| How to download or build the compiler | [Building](docs/BUILDING.md) |
| How the compiler should work, and what exists | [Compiler](docs/COMPILER.md) |

## Install

Mote runs on macOS with a 64-bit Intel processor, and on Linux with 64-bit Intel or ARM. It needs nothing else: no C compiler and no libraries.
One command installs it, without an administrator:

```sh
curl -fsSL https://github.com/mote-lang/mote/releases/latest/download/install.sh | bash
echo 'void main() { print("hi"); }' | mote run -
mote upgrade            # later: changes to the newest version
```

The versions are in `~/.mote`, and `~/.local/bin/mote` is a link to the one in use. To remove Mote, delete both.
[Getting and building the compiler](docs/BUILDING.md) says more, also how to download a package without the installer.

## Build it from source

This needs `git`, `make` and `curl`, and Python for the tests. No C compiler is used. The first `make` downloads an older
compiler, which builds this one.
[Getting and building the compiler](docs/BUILDING.md) explains more: updating, older versions, and changing it.

```sh
git clone https://github.com/mote-lang/mote.git
cd mote
make                              # builds the compiler with an older one
bin/mote run tests/run/items.mt   # compiles and runs a program, with limits on time and memory
echo 'void main() { print("hi"); }' | bin/mote run -   # the same without any file
bin/mote build --for arm tests/run/items.mt -o items   # a program for another system, here Linux on ARM
bin/mote session                  # keeps several files in memory, until you save them: type `help`
bin/mote check --json file.mt     # only looks for mistakes
bin/mote outline std/strings      # shows what a file or a part of the library offers
make test
```

The limits stop a program that runs too long or takes too much memory. **They are not a sandbox**: that
is step 2 of the roadmap.

## Licence

[Apache License 2.0](LICENSE). It covers every version in this repository, including the older ones that have no
licence file. Contributions are accepted under the same licence.
