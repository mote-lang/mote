# Mote: design and direction

Written 2026-12-30, updated 2026-12-31. The language of `SYNTAX.md` works, and its compiler is written
in Mote. Permissions exist for servers only. Tasks and the sandbox do not exist yet. This document records what has been
decided about the language, what is proposed, and why.

Mote is a simple, memory-safe language for servers and edge devices. Its programs should be small, need little memory
and compile fast. Code written by AI agents is its second purpose: `AGENTIC_AI.md` explains that one and its risks, `SYNTAX.md` describes how programs are written, `COMPILER.md` how the
compiler should work, and `ROADMAP.md` the order of work and what is still open.

## 1. What is decided

1. **Purpose.** Mote is a simple language for server and edge programs. The goals are in the table below. Serving
   AI agents comes second: when the two conflict, the goals in the table win. Changed on 2027-01-01. Before, AI agents came first.
2. **Syntax similar to Java and JavaScript.** It is familiar to people and to AIs.
3. **Ideas from Rust and Java.** Ownership and borrowing come from Rust, so there is no garbage
   collector. Number types come from Java.
4. **Compiled to native machine code.**
5. **A self-hosted compiler.** Mote's compiler is written in Mote.
6. **No C.** The compiler and the runtime are written in Mote, and the compiler makes executable files itself.
   The first compiler was written in C, and was deleted once this worked on macOS and Linux.
7. **No object-oriented programming.** Programs are made of functions and plain data: no classes,
   inheritance, interfaces or `this`.
8. **Simple ideas first.** There is one way to write each thing. Calls are always `add(mut ref
   items, x)`, never `items.add(x)`, and variables always state their type.
9. **Linux is the first place where unreviewed code runs.** Development happens on a Mac.

### The goals

| Goal | Means | State |
|---|---|---|
| **Simple** | Few rules, and one way to write each thing | small, but ownership must be learned |
| **Small programs** | A small executable file that needs nothing else | works: 14 KB for the smallest on Linux. Larger programs take about twice as much as in C |
| **Little memory** | No garbage collector, and no large runtime | works for small programs, but text and growing lists need more than in C or Rust |
| **Fast compiling** | Too short to notice | works: about 0.05 seconds for a small program, and 0.25 for 1,000 functions |
| **Memory safe** | No program can read or write memory that is not its own, or that was freed | works, as far as the compiler has no mistakes |
| **Servers and edge devices** | Networking, files, many tasks at once, and ARM processors | a small web server and Linux on ARM work: see "Permissions". Files and tasks are missing |
| **No disk needed** | Write, compile and run a program in memory only. `mote build` still makes the same file as always | works: see "Working without a disk" |

`MEASUREMENTS.md` compares Mote with Rust, Go and C.

### What the purpose rules out

- **No raw memory access or `unsafe` in ordinary programs.** Mote is not for hardware or operating
  systems. Only the runtime has such operations.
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
| The whole program was checked before anything ran, including code that is rarely reached. JavaScript ran without complaint while a misspelled name sat in an unused branch | Keep this |
| Programs were useful with very few powers: they calculate, use memory and threads, read input and print | Start with few powers, and add each one deliberately |
| With no global variables, a function could be understood from its body and the signatures it uses | Keep this |
| The compiler processed 1,392 lines in 26 ms | Checking need not be the slow part |
| Borrows exist only as parameters, so no lifetime annotations were needed | Keep the principle, and extend it only to loops and `switch` |
| Moving arrays into tasks made data races impossible to compile | Keep this |
| Overflow, bounds and division checks stopped programs with a line number | Keep this |
| No structs, so the compiler used number arrays with named offsets, which the checker could not verify | Structs belong in the first version |
| Text was only an array of numbers | A text type belongs in the first version |
| The compiler stopped at the first error | Report several errors from the first version |
| Source to result took 0.4 to 0.6 seconds, nearly all of it outside the compiler itself | See "Where the waiting time goes" in `COMPILER.md` |
| Every value lived in a stack slot: easy to verify, but 2.4 times slower than JavaScript on one core | Leave optimising to an existing compiler at first. A prime-counting test ran 6 times faster than in Python, but speed on one core is not the argument for Mote |
| The generator targeted 64-bit Intel macOS only | Do not tie the design to one processor |
| Each task was a full thread, and 100,000 nested tasks failed | Limit the number of tasks, or use a worker pool |
| Runaway recursion ended in a segmentation fault without a line number | Check the stack depth and report it like any other error |

## 3. Proposed design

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

### Modules
Decided on 2026-12-31. `SYNTAX.md` section 18 has the rules.

| Decision | Why |
|---|---|
| A file is a module, and nothing else declares one | One way to divide a program |
| Private unless `public` | A library can change its insides, and an agent has less to read |
| Always `prices.total(...)`, never plain `total(...)` | The call says where the function comes from, and names never clash. JavaScript's `import { total } from` is shorter, but hides it |
| No imports in a circle | Each file can be understood after the ones it imports |
| Everything is compiled together, from source | Every check covers libraries too, and there is no linker. A compiled library would escape the checks |
| The compiler says which files it needs, and `bin/mote` reads them | The compiler still needs no permission to open files |

**The library that comes with Mote** is in `std/`, and is ordinary Mote: it cannot use raw memory, so a mistake in it is
as harmless as one in any program. What needs raw memory or takes any type stays built in. The part for text is called
`strings`, because a variable cannot have the name of an imported module, and many are called `text`.

`mote outline` copies the comments of a file. In a library of others they are text that nobody has checked, and an agent
must not take them for instructions, just as when it reads the file itself.

**Libraries of others**, when they come, are copied into the project as source, with checksums. There are no install
scripts. As long as Mote has no files or networking, a library can only compute: it can be wrong or slow, but it cannot
reach anything.

### Working without a disk
Decided and built on 2027-01-01. `mote run` keeps the program that it makes in memory, and writes nothing to a disk. With
`mote run -` the source comes from the input too, so that no file is needed at all. This suits devices without a disk, and
short cycles of changing and running.

- **The program is the same.** The bytes that are run are those that `mote build` saves, so a program that works in
  memory works as a file.
- **A helper starts it.** `mote-start` gets the program from the compiler, puts each part where it belongs, over its own
  code, and jumps to the start. So the program has a process of its own, with its limits, and never runs inside the compiler.
- **Nothing else can start programs.** The helper is built from the runtime and is a file of its own. Mote programs and the
  compiler did not get a new power.
- **The same way on macOS and Linux.** On macOS it is also much faster, because the system examines every new
  executable file: a small program runs 78 ms after a change, instead of 366.
- **Nothing is kept between runs.** Before, `mote run` saved each program to start it faster the next time. Now it always
  compiles, which takes about 0.25 seconds for 1,000 functions.

**A session** keeps the source in memory as well, also for programs of several files. `mote session` reads commands from its input:

```
file shop/prices.mt
public int twice(int n) { return n * 2; }
.
file main.mt
import shop/prices;
void main() { print(prices.twice(21)); }
.
run main.mt
save my_shop
```

`file` keeps the lines up to one with only a dot, or another word that follows the name. Each reply ends with a line such as `done 0`, with the exit
code. `input` sets what programs read, `build` writes a finished program, and `help` lists the rest.

| Decision | Why |
|---|---|
| It is part of the `mote` command, and the files are in variables of the shell | No new program, and Mote programs still cannot start others |
| Text ends with a line, and not after a number of bytes | People can type it, and AI agents count badly |
| `--done WORD` changes the word that ends a reply | A program could print `done 0`. It cannot know a word that the caller made up |
| Imports find only files of the session, and the library | What runs is what was sent, and not what happens to be on the disk |
| Only `save` and `build` write to the disk | That is the point of it |
| It takes no `--allow` | A server never ends, so the session would wait for ever. `mote run` can start one |

A change means sending the whole file again. 100 KB take about 0.4 seconds, because the shell reads slowly.

A system that forbids programs to make memory executable cannot use it, and needs `mote build`. None was tried. A source that exists only in
memory is lost in a crash, so whoever works that way must save it: Mote does not.

### Permissions

The agent writes the source, so a permission written there cannot also be the approval. There are
two separate parts:

1. **The source asks.** Each module declares what it needs, and the compiler rejects any use that
   was not declared.
2. **Someone else grants.** The approval is kept outside the source, where the agent cannot write,
   and is given when the program is run. The operating system enforces it too.

**Built on 2027-01-01, for the first power: being a server.**

| Decision | Why |
|---|---|
| The import is the declaration. `import std/http;` is the only way to the network | Nothing new to learn, and every file that uses it shows it at the top |
| The raw functions, such as `netListen`, can be called only from `std/` | A program never holds a socket, so it cannot forge, leak or forget one |
| Allowed with `mote run --allow listen:8080`, or `MOTE_ALLOW` for a program that was built | It is outside the source, and names the port |
| `listen` is for this computer only, and `listen-public` for all | Opening a program to the world is a separate step |
| `mote run` ignores a `MOTE_ALLOW` that is already set | Nothing is allowed by a setting that was forgotten |
| Not being allowed is a `Fail` and not a stop | The program can say what it needs |
| `http.serve` calls a function for each request | How the server waits can change without a change to programs |
| One worker watches all connections, and answers run one at a time | `state` needs no locks, the language needs nothing new, and a connection costs little memory. Waiting was the limit, not the processor |

Three other ways to answer many requests were considered. Several copies of the server could use more cores, but each would have its own `state`:
this may come as a choice when a server is started. Threads that share `state` need locks, and a runtime made for
threads. Tasks that send messages need new syntax. An `answer` that waits for another server will need one of them.

**Missing:** the operating system does not enforce it yet. The runtime refuses, so a mistake in the compiler could get around it.
That is step 2 of the roadmap. Connecting to other servers and using files will need powers of their own.
