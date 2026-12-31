# Mote: design and direction

Written 2026-12-30. **Nothing described here has been built.** This document records what has been
decided, what is proposed, and what is still open.

Mote is a planned language for code written by AI agents: strict enough to catch many mistakes
before running, and limited enough that unreviewed code can do little harm. `AGENTIC_AI.md` explains
that purpose and its risks, and `SYNTAX.md` describes how programs are written. This document covers
the design of the language and compiler.

## 1. What is decided

1. **Purpose.** Mote is for code written by AI agents. When goals conflict, this one wins.
2. **Syntax similar to Java and JavaScript.** It is familiar to people and to AIs.
3. **Ideas from Rust and Java.** Ownership and borrowing come from Rust, so there is no garbage
   collector. Number types come from Java.
4. **Compiled to native machine code.**
5. **A self-hosted compiler.** Mote's compiler will eventually be written in Mote.
6. **The first compiler is written in C, and kept simple.** The compiler written in Mote will replace
   it, so it does not need to be good at everything. C is small, available everywhere, and needed to
   build a runtime.
7. **No object-oriented programming.** Programs are made of functions and plain data: no classes,
   inheritance, interfaces or `this`.
8. **Simple ideas first.** There is one way to write each thing. Calls are always `add(mut ref
   items, x)`, never `items.add(x)`, and variables always state their type.
9. **Linux is the first place where unreviewed code runs.** Development happens on a Mac.

### What the purpose rules out

- **No raw memory access or `unsafe` in ordinary programs.** Mote is not for hardware or operating
  systems. If the runtime ever needs such a feature, only the runtime may use it.
- **No calls to C from ordinary programs.** They would bypass every check and every permission.
- **No hidden powers.** Reaching a file or the network must be visible in the program's
  declarations. Declaring is only asking: see "Permissions" in section 3.

### Where the decisions pull against each other

| Tension | Proposed answer |
|---|---|
| Ownership is what AIs are most likely to get stuck on | Measure it before building (step 0). Keep the rules few, and make each error say how to fix it |
| Native code is harder to contain than WebAssembly | Always run it in a separate process with limits set by the operating system. The checker is never the only wall |
| Self-hosting takes effort that agents do not benefit from | Do it only after step 3 has shown that the language is useful. Then it saves writing later features twice |

## 2. Lessons from a prototype

A small prototype language with the same ownership model was built before Mote. Mote does not share
its code. The figures below come from the prototype and are not promises about Mote.

| What the prototype showed | What it means for Mote |
|---|---|
| Borrows exist only as parameters, so no lifetime annotations were needed | Keep the principle, and extend it only to loops and `switch` |
| Moving arrays into tasks made data races impossible to compile | Keep this |
| Overflow, bounds and division checks stopped programs with a line number | Keep this |
| No structs, so the compiler used number arrays with named offsets, which the checker could not verify | Structs belong in the first version |
| Text was only an array of numbers | A text type belongs in the first version |
| The compiler stopped at the first error | Report several errors from the first version |
| Source to result took 0.4 to 0.6 seconds, nearly all of it outside the compiler itself | See "Where the waiting time goes" below |
| Every value lived in a stack slot: easy to verify, but 2.4 times slower than JavaScript on one core | Leave optimising to an existing compiler at first |
| The generator targeted 64-bit Intel macOS only | Do not tie the design to one processor |
| Each task was a full thread, and 100,000 nested tasks failed | Limit the number of tasks, or use a worker pool |
| Runaway recursion ended in a segmentation fault without a line number | Check the stack depth and report it like any other error |

### Where the waiting time goes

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

## 3. Proposed design

```
source -> lexer -> parser -> tree -> checker -> typed tree -> C -> C compiler -> native code
                                        |
                                        +--> errors, for people and for machines
```

A separate intermediate form can wait until Mote stops generating C.

### The language

| Proposal | Why | Cost |
|---|---|---|
| One owner per value; using it moves it | Freed once, automatically | Programs must say when they lend instead of move |
| Functions stand on their own, outside any class | No `static`, no wrapper, less to write | Unlike Java, though familiar from JavaScript |
| Numbers and booleans are copied, not moved | Ownership matters only where there is memory to free | Two kinds of value to explain |
| A borrow lasts only for a call, a loop or a `switch` | It can never outlive its owner, so no lifetime annotations | A borrow cannot be returned or stored |
| Tasks take ownership and cannot borrow | No data races | Tasks cannot share even read-only data |
| An unjoined task is waited for at end of scope | No task outlives the code that owns it | Leaving a scope can block |
| Overflow, bounds and division checked at run time | Mistakes stop the program instead of corrupting it | Extra instructions |
| Immutable unless marked `mut` | Changes are visible where they happen | More typing |
| No global variables | A function can be understood on its own | State must be passed along |
| Permissions declared in the source | A reviewer sees what code can reach | More to write, and a system to design |
| Contracts on functions | A claim can be tested automatically | Extra work at run time |
| No `null` | A whole class of Java mistakes disappears | "Nothing here" needs its own type |
| No exceptions | Every way a function can end is visible in its signature | Callers must handle failures |
| Same input, same output, unless tasks print | An agent can repeat a failure and trust a fix | Randomness and time become permissions |

A sketch of the style. `SYNTAX.md` has the full description:

```java
struct Item {
    String name;
    long cents;
    int count;
}

long total(ref List<Item> items) {          // borrowed: read-only, not freed here
    mut long sum = 0;
    for (ref Item item : items) {
        sum += item.cents * item.count;     // int widens to long, overflow is checked
    }
    return sum;
}
```

### What comes from where

The guiding rule: **ideas from Rust, written the way Java or JavaScript would write them.** Where
the two disagree, choose the form an AI already knows, unless it would behave differently from what
that AI expects. Looking like Java but acting differently is acceptable only when the difference
shows up as an error, as with moves and overflow. A silent difference is worse than unfamiliar
syntax. This is why `break` directly inside a `switch` is an error: in Java it leaves the `switch`, and
here it would have left the loop around it.

| From Rust | From Java | From JavaScript |
|---|---|---|
| Ownership, moves and `ref` / `mut ref` | Type before name: `long sum` | Functions outside any class |
| Immutable unless marked `mut` | `int`, `long`, `double`, `boolean`, `byte` | `{ name: value }` to create data |
| Enums that carry data | `switch` with `->`, `for (int x : list)`, `for (int i = 0; i < n; i++)` | `[1, 2, 3]` to create a list |
| `Option` and `Result`, and `?` to pass a failure on | `String`, `List<T>`, `Map<K, V>` | Maps keep the order in which keys were added |
| `struct` as plain data | Braces, operators and `//` comments | |

**Left out on purpose**

| Left out | From | Why |
|---|---|---|
| Classes, inheritance, interfaces, overriding | Java | No OOP. What a call runs is always known from its name |
| `null` and exceptions | Java | Replaced by `Option` and `Result` |
| Lifetimes, traits, macros, `unsafe` | Rust | The hardest parts to get right, or a way around the checks |
| Arrays beside lists, `var`, `++` outside a loop header, `a ? b : c`, methods | Java, JavaScript | Second ways to write something |
| Automatic conversions, `==` against `===`, `undefined` | JavaScript | They hide mistakes |

Without interfaces, code cannot be written against "anything that can be printed". Enums cover many
such cases, when all the kinds are known in advance.

### Numbers

| Type | Meaning | In the first version |
|---|---|---|
| `int` | 32-bit whole number | yes |
| `long` | 64-bit whole number | yes |
| `double` | 64-bit floating point | yes |
| `byte` | 8 bits, for raw data | yes |
| `short`, `float` | smaller versions | no: rarely needed |
| `char` | 16 bits in Java | no: it cannot hold every character |

The names and sizes are Java's. Some behaviour is stricter:

- **Overflow stops the program.** Java silently wraps around, which gives wrong results.
- **Conversions that can lose something must be written out**, including `long` to `double`, which
  Java does silently. `byte` to `int`, `long` or `double`, and `int` to `long` or `double`, are always
  exact, so they are automatic.
- **`byte` runs from 0 to 255.** Java's runs from -128 to 127, a common source of mistakes.
- **Whole-number division drops the remainder**, as in Java: `7 / 2` is `3`.
- **`double` follows the usual standard**, as in Java. `0.1 + 0.2` is not exactly `0.3`, so money
  should be counted in whole cents. An exact decimal type, like Java's `BigDecimal`, can come later.

### Structs

- **Ownership.** A struct has one owner, like a list, and frees its fields with it.
- **Moving a field out.** Forbidden at first. Allowing it means tracking partly moved structs.
- **Lists of structs.** Store the structs inside the list, and borrow an item to use it. `swap` and
  `removeAt` move whole items, so that sorting and removing need no copies.
- **Types that contain themselves.** Allowed through a list, a map or an enum case. The compiler
  stores such an enum value separately, so programs need nothing like Rust's `Box`. The cost is
  memory use that the source does not show.
- **Borrow conflicts.** Different fields can be borrowed separately. State is passed along in structs,
  because there are no globals, so reading one field while changing another is common. The checker
  compares the field names up to the first index: beyond that, everything counts as the whole list.

### What borrowing cannot do

A borrow lasts only for a call, a loop or a `switch`, so **no function can return one**. While a
loop borrows a list, nothing may change that list. `show(ref items[i])` works, but a function that
finds an item and lends it to its caller cannot be written. It has to return an index, or a copy.
This affects lists, maps and any search, so it is the rule most worth watching in step 0.

Looking up a key in a map does not need a copy, because a `switch` can hold the borrow:
`switch (mut ref orders[name])` lends the value inside the map. The `None` case borrows nothing, so
that a missing key can be added there. `get` still returns a copy, for small values.

### Failures

- **A mistake in the program stops it**, such as overflow, a bad index or a broken contract. `stop`
  does the same on purpose.
- **An expected failure is a return value**, such as text that is not a number or a missing file.
  The caller cannot ignore it.

`Result<T>` holds either a value or a failure message, and `Option<T>` a value or nothing. Both come
from Rust, and so does `?`, which passes a failure on to the caller. They are built in, like
`List<T>`. Programs cannot define types of this kind at first.

**Getting a value out must never need an invented one.** A `switch` is not a value, and a variable needs
a starting value, so without help an agent would write `mut int price = 0;` and silently continue with
0 when nothing was found. `orElse`, `orStop` and `orFail` make the choice visible instead.

### Contracts

- `requires` states what the caller must ensure, and `ensures` what the function promises.
- A broken contract stops the program and says which side broke it.
- A contract may call only functions that change nothing and need no permissions. Otherwise checking
  could alter the result.
- `ensures` cannot mention a parameter that was moved away. It needs a way to refer to the earlier
  value of one that was changed.
- `ensures case Some(i) -> ...` applies only when that case is returned. Functions that may find nothing
  or fail are among the ones most worth checking.
- Properties of whole lists, such as "is sorted", are written as ordinary functions.

### Permissions

The agent writes the source, so a permission written there cannot also be the approval. There are
two separate parts:

1. **The source asks.** Each module declares what it needs, and the compiler rejects any use that
   was not declared.
2. **Someone else grants.** The approval is kept outside the source, where the agent cannot write,
   and is given when the program is run. The operating system enforces it too.

### Errors

Errors are the main thing an agent reads, so they are part of the design and not an afterthought.
Each one should have:

- a fixed code for the rule that was broken
- the file, line and column
- what is wrong, in one sentence
- the related place, such as where a value was moved
- a suggested fix, only when the compiler is sure of it

Text copied from the source or a library must be in its own field, marked as quoted. Otherwise a
hostile comment or name could pass as a message from the compiler.

They should be available both as text and in a machine-readable format such as JSON. Failures at run
time should use the same format.

### Notes for whoever writes the compiler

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

### The first compiler, in C

Its job is to run the early steps and then to compile the first compiler written in Mote, which
replaces it. **It can therefore be simple, but it cannot be unsafe**, because until step 4 it is the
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

## 4. Steps

These are proposals, not commitments. The order follows one principle: **build next whatever
teaches us most about whether agents benefit**, and not whatever is most useful for
the compiler itself. Self-hosting is the one exception, and it waits until step 3 has answered that
question.

### Step 0: Test the idea
`STEP0.md` has the full plan, including the tasks and the pass mark. In short:

Give an AI a short description of the prototype language and a set of small tasks. Record how many
attempts each takes, whether the result is right, and which rules cause trouble.

- **Compare with Python, TypeScript and Rust.** Rust matters most. AIs know it well and it has
  ownership too. Trouble in the prototype but not in Rust points to an unfamiliar language, which
  better descriptions and errors can improve. Trouble in both points to ownership itself.
- **Use hidden tests** that the AI does not see, or it can aim at them.
- **Choose tasks the prototype can express.** It has no structs or real text, and failures caused by
  that say nothing about Mote. A second, smaller test covers Mote's own syntax with a parser.
- **Test contracts too.** They are a main claim, and can be tested without a compiler: AIs write
  contracts for the tasks, and these are tried on programs known to be wrong. The rest of the test
  shows whether AIs can cope with Mote, not whether it helps them.
- **Set the pass mark before starting**, so that the result cannot be explained away.

**If ownership is the obstacle, change that decision before building on it.** The main alternative
is to copy values by default, with the compiler removing copies it can prove unnecessary. That is
easier to write, but its cost is harder to see.

This change would be possible later too. A program that passes the move checks should give the same
results if values were copied instead, so "used after move" errors could become copies without
breaking existing programs. The reverse would break them. Starting strict is therefore the safer
choice.

### Step 1: A small language, complete enough for real tasks
Numbers, booleans, text, structs, enums with `switch`, growable lists, maps, functions, ownership,
run-time checks, `Option` and `Result`. Several errors per run, in both formats. One source file per
program. No tasks, files or networking yet.

Lists belong here because most everyday programs do not know their sizes in advance. Growing a list
moves its contents, so it must require a `mut ref` to the whole list.

Run every program in a separate process with a limit on time and memory **from the first day**. An
agent will write an endless loop early on.

### Step 2: A sandbox worth trusting
Block files, networking and other processes through the operating system, on Linux first. Its tools
for this are documented and widely used, while the Mac's command-line sandbox is deprecated. Then
try deliberately to escape.

### Step 3: Contracts
Start by checking them at run time. Proving them in advance is a much larger project.

**Repeat step 0 with Mote here.** Step 0 tested contracts only for whole programs, and not whether they
help an agent correct itself. Contracts and better errors are main claims, so this is the point to
decide whether Mote deserves the remaining steps.

**This decision cannot judge permissions**, the third main claim, because they come in step 5. If
contracts did badly in step 0 or do badly here, permissions become Mote's main case. Then build a small
version of step 5 before step 4 and judge that first, even though the C compiler has to grow for it.

### Step 4: Self-hosting
Rewrite the compiler in Mote. By now the language has the structs, text, lists and maps that a
compiler needs. The compiler is a single source file at this point, because modules come later.

It comes here so that the C compiler can stay a simple start: it never needs modules, permissions or
tasks. Those are written once, in Mote. The cost is that agents wait longer for files and networking.

The first version in Mote does the same as the C compiler and no more, so that the two can be compared
on every test. Better errors, speed and further features are then added in Mote only. The C compiler
is frozen and kept as the seed: the starting point from which every later version can be rebuilt.

### Step 5: Modules and permissions, then the first powers
Permissions belong to modules, so programs of several files come first. Design permissions before
adding files or networking, so that neither ever exists without them.

### Step 6: Tasks
Decide how many may run at once, and whether they share a pool of threads.

## 5. Rules for self-hosting

These apply once step 4 begins:

- **A feature takes two steps.** First teach the compiler the feature without using it. Only the
  next generation may use it in the compiler's source.
- **A generation must reproduce itself.** The new compiler builds itself twice, and the two outputs
  must be identical. This does not catch a bug that reproduces faithfully, so the tests must pass
  too.
- **Freeze a version before using its new feature**, or the chain back to the first compiler breaks.
  Automate this, because it is easy to forget by hand.
- **The seed must be provable.** Rebuilding every generation from the start must give the same
  compiler that is distributed.

Tests should exist from step 1, both for programs that must work and for ones that must be
rejected.

## 6. Open questions

**To answer before step 1**
- **Is a borrow written `ref` or `&`?** Recommended: `ref`, unless part B of step 0 shows that AIs do
  clearly better with `&`. `SYNTAX.md` section 18 shows both.
- **What does generated code target?** Recommended: generate C, as section 3 assumes. It gives
  several processors and good speed for little work.
- **What is text?** Recommended: `String` as in Java by name, but always valid UTF-8, with raw data
  as `List<byte>`. It is owned like a list, not shared as in Java.

**Later**
- Can programs define their own types and functions that take a type, such as `Tree<T>`? Not at
  first.
- Do functions as values (closures) belong in the language? They are natural in JavaScript, but they
  can hold on to borrowed data. Not at first.
- What exactly does a permission cover, and where is it written?
