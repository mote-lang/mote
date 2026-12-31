# Mote: the compiler

Written 2026-12-30, updated 2026-12-31. The compiler is written in Mote and compiles itself. This document is for whoever writes the
compiler. `SYNTAX.md` describes the language it accepts, and `ROADMAP.md` the steps mentioned here.

## 1. How it works

```
source -> lexer -> parser -> tree -> checker -> typed tree -> C -> C compiler -> native code
                                        |
                                        +--> errors, for people and for machines
```

A separate intermediate form can wait until Mote stops generating C.

**What exists:**

| Path | Holds |
|---|---|
| `compiler/mote.mote` | the compiler. It reads standard input and writes C or errors, as its first lines explain |
| `compiler/stages/` | earlier versions of it, one for each step from the seed. Never changed |
| `seed/` | the first compiler, in C. Frozen: only repairs |
| `runtime/mote_runtime.h` | what every compiled program includes: text, lists, maps, checked arithmetic and limits |
| `bin/mote` | the command that connects the compiler, the C compiler and the program |
| `tests/` | see the top of `run.py` |

| Command | Does |
|---|---|
| `make` | builds every stage from the seed, then the compiler twice, and checks that it reproduces itself |
| `make test` | runs the tests, which include the complete examples in the documents |
| `make fuzz` | feeds the compiler damaged programs, and runs the ones that it accepts |
| `make test-seed`, `make compare` | test the seed, and check that stage 1 answers exactly as it does |
| `make freeze` | makes the current compiler the next stage |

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

## 3. The first compiler, in C

It exists, in `seed/`. This section records what was asked of it. Its job was to run the early steps and
then to compile the first compiler written in Mote, which replaced it. **It can therefore be simple, but it cannot be unsafe**, because until step 4 it is the
only compiler, and it runs code that nobody has reviewed.

| Can be simpler | Cannot be left out |
|---|---|
| No optimising: the C compiler does that | Every ownership, type and run-time check |
| Slow but obvious methods, such as searching a list | Correct results, or a clear stop |
| Plain wording in errors, and few suggested fixes | Several errors per run, with codes and positions, as text and JSON |
| Rare features refused with a "not supported yet" error | Everything the compiler written in Mote uses |
| No modules, permissions or tasks: they come after it is replaced | Contracts checked at run time, which step 3 needs |

A feature that is refused is fine. One that is accepted but not checked is not. The contract and
error tests in step 3 judge this compiler, so error wording that they depend on must be good by then.

- **C does not protect the compiler from its own mistakes**, and the compiler reads code that nobody
  has reviewed. Build and test it with the address and undefined-behaviour sanitizers, and feed it
  random and broken input regularly.
- **Keep memory simple.** Allocate from one region and free it all when the compiler exits.
- **Use plain, standard C with no dependencies**, so that it builds anywhere and is easier to
  rewrite in Mote later.
- **Generated C must not rely on undefined behaviour.** Signed overflow, for example, is undefined
  in C, so every check must happen before the operation or use the compiler's checked arithmetic.
- **Generated C must fix the order of evaluation.** C may evaluate the arguments of a call in any
  order, which would break the rule that checker and generator agree on order. Store each part in a
  temporary variable first.
- **An error from the C compiler is a bug in Mote**, never the agent's mistake. Report it as an
  internal error, so that the agent does not try to fix its own code.

## 4. Notes on checking and generating code

- **The checker and generator must visit expressions in the same order.** The checker's idea of
  what has been moved is only true if the generated code evaluates things in that order.
- **A value moved on only one branch must still be freed exactly once.** One simple way
  is to set a moved variable to zero, because freeing zero does nothing.
- **A call's `mut ref` borrow starts after its arguments are worked out.** Later arguments may read
  the borrowed value but not change or move it, so an address taken early stays valid.
- **Freeing deeply nested data must not exhaust the stack.** A long chain of enum values is enough to
  do it if each one frees the next by recursion.
- **The compiler should need no permissions of its own.** It can read source from standard
  input and write to standard output. Multi-file programs will need another answer.

## 5. Rules for self-hosting

`make` and `make freeze` automate these:

- **A feature takes two steps.** First teach the compiler the feature without using it. Only the
  next generation may use it in the compiler's source.
- **A generation must reproduce itself.** The new compiler builds itself twice, and the two outputs
  must be identical. This does not catch a bug that reproduces faithfully, so the tests must pass
  too.
- **Freeze a version before using its new feature**, or the chain back to the first compiler breaks.
  `make` fails if `compiler/mote.mote` uses something that the last stage does not understand. Then run
  `make freeze` on the version before it.
- **A stage is never changed, and the runtime only grows**, because old stages still use it. The one
  exception is a mistake in stage 1 and the seed: repair both, so that `make compare` still passes.
- **The seed must be provable.** Rebuilding every generation from the start must give the same
  compiler that is distributed.

**The stages so far**

| Stage | Adds |
|---|---|
| 1 | nothing: it gives exactly the same output as the seed |
| 2 | `sort`, and similar names in errors |
| current | uses `sort` |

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

Most of the wait is the first run of a new file, probably because macOS checks it. Generating C
instead of assembly would add little for small programs. The larger gain is to avoid creating a new
executable each time, or to run on a system without this delay. Linux has not been measured.
