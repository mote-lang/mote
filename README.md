# Mote

A programming language for code written by AI agents: strict enough to catch many mistakes
before running, and limited enough that unreviewed code can do little harm.

**Status: early, but it works.** The compiler is written in Mote and compiles itself. Programs are one
file, and can only print and read their input. Whether Mote really helps AIs
[has not been tested yet](docs/STEP0.md).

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
| Why the language is the way it is | [Design](docs/DESIGN.md) |
| What happens next, and what is undecided | [Roadmap](docs/ROADMAP.md) |
| How the idea will be tested with AIs | [Step 0](docs/STEP0.md) |
| How the compiler should work, and what exists | [Compiler](docs/COMPILER.md) |

## Try it

It needs a C compiler and `make`, and Python for the tests. It has been tried only on a Mac.

```sh
make                                # builds the compiler, starting from the one in C
bin/mote run tests/run/items.mote   # compiles and runs a program, with limits on time and memory
bin/mote check --json file.mote     # only looks for mistakes
make test
```

The limits stop a program that runs too long or takes too much memory. **They are not a sandbox**: that
is step 2 of the roadmap.
