# Mote

A planned programming language for code written by AI agents: strict enough to catch many mistakes
before running, and limited enough that unreviewed code can do little harm.

**Status: early design.** There is a parser, but no compiler yet. The next step is to
[test the idea with AIs](docs/STEP0.md) before building one.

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
| How the idea will be tested first | [Step 0](docs/STEP0.md) |
| How the compiler should work, and what exists | [Compiler](docs/COMPILER.md) |

To try the parser: `make && build/mote-parse tests/ok/items.mote`. `make test` runs the tests.
