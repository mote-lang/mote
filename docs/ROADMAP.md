# Mote: roadmap

Written 2026-12-30, updated 2026-12-31. This document says what happens next, and lists everything that is not decided.

## 1. Where the project is

**The compiler is written in Mote and compiles itself.** Steps 1 and 4 are done, and contracts are
checked at run time. Steps 0 and 2 were passed over, so two things are missing:

- **Only a small test with AIs.** They can write correct Mote, but need more tokens than for other languages. Whether
  Mote helps them is still open. `STEP0.md` has the results.
- **There is no sandbox.** Programs have limits on time and memory. The language gives them no way to
  use files, or to be a server without permission, but nothing stops them if the compiler has a mistake.

The compiler makes executable files itself, for macOS and Linux on 64-bit Intel, and for Linux on 64-bit ARM. The C that it started from is gone.

**The purpose changed on 2027-01-01:** servers and edge devices come first, and AI agents second. `DESIGN.md` has the goals.

**Next, in this order:**

1. **Step 7, done:** the size of programs, their memory and the time to compile, against Rust, Go and C. `MEASUREMENTS.md` has
   the results. Mote is small and compiles fast, but its programs run slowly.
2. **Step 8, done:** compile and run programs in memory only.
3. **Step 5, first part done:** a small HTTP server works, and needs permission. Next are files, and connecting to others.
4. **Step 6:** tasks, so that a server can answer many requests at once.
5. **Step 9, done for Linux:** ARM.

The test of contracts is paused, and can go on from its saved results. Step 2 is still needed before code that nobody reviewed is run.

| Step | Builds | State |
|---|---|---|
| 0 | A test of the idea with AIs | two trials done, contracts not tested |
| 1 | A small language, complete enough for real tasks | done |
| 2 | A sandbox worth trusting | only the limits on time and memory |
| 3 | Contracts, then the decision whether to continue | contracts work, the test with AIs is open |
| 4 | Self-hosting | done |
| 5 | Modules and permissions, then files and networking | modules and a web server work, with a permission for it |
| 6 | Tasks | not started |
| 7 | Measurements against other languages | done, `make bench` repeats them |
| 8 | Working without a disk | done for programs of one file, and for running all others |
| 9 | ARM processors | Linux works, but was only tried on an emulated processor |

## 2. Steps

These are proposals, not commitments. The numbers are names and not the order, which is in section 1. Steps 0 to 6 were
written when AI agents were the main purpose, and their order followed from what would teach us most about agents. Now
the goals in `DESIGN.md` decide.

### Step 0: Test the idea
Find out whether AIs can cope with ownership and an unfamiliar language, and whether contracts catch
mistakes that ordinary tests miss. This was meant to come before the compiler. `STEP0.md` has the plan,
the tasks, the pass marks and the cost.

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

**Test with AIs again here.** Step 0 tests contracts only for whole programs, and not whether they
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
was to be kept as the starting point from which every later version can be rebuilt.

**Later decision:** no C at all. The compiler now writes machine code and has its runtime in Mote, so the C was
deleted. `COMPILER.md` section 3 says where to find it.

### Step 5: Modules and permissions, then the first powers
**Modules work.** What makes code reusable comes in this order, and each part can be judged before the next:

1. **Done:** the compiler is divided into 14 modules. It is the largest Mote program, so it was the real test of the
   design. The rule against circles cost nothing: only two small functions had to move. Of 440 declarations, 184
   became public. The price of always writing the module's name is long lines, above all in lists of parameters.
2. **Started:** a small standard library in ordinary Mote, without raw memory. `std/strings` has the text functions that
   were missing, and `std/lists` a few for lists. Calls to functions and methods that other languages have, such as `toUpperCase`, get an error that
   names the right one.
3. **Done:** `mote outline file.mt` shows only the public declarations, contracts and comments, so that an agent need
   not read a whole library.
4. **Started:** functions that take a type, such as `void reverse<T>(mut ref List<T> items)`, and functions that are
   given to functions both work, and `std/lists` can sort by any rule. Structs and enums that take a type, such as
   `Set<T>`, wait for a test with AIs. `GENERICS.md` has the stages and the reasons.
5. Libraries of others, together with permissions.

Permissions belong to modules, so programs of several files come first. Design permissions before
adding files or networking, so that neither ever exists without them.

### Step 6: Tasks
Decide how many may run at once, and whether they share a pool of threads.

### Step 7: Measurements
The same few programs in Mote, Rust, Go and C: the size of the executable, the most memory used, the time to compile
and the time to run. One command repeats them, so that a change that makes Mote larger or slower is seen. Each of the other
languages is measured with its usual settings and with those for small programs.

### Step 8: Working without a disk
**Done** on macOS and Linux: `mote run` writes no file, and `mote run -` reads the program from the input. `mote session` keeps
programs of several files in memory. `DESIGN.md` says how.

### Step 9: ARM
**Done for Linux.** `mote build --for arm` makes a program for 64-bit ARM on any system, and the compiler itself runs there. All tests
pass, and the compilers made on ARM and on a Mac are the same byte for byte.

- **It was only tried on an emulated processor.** A real one is stricter about code that was just written to memory, which `mote run`
  depends on, and may use larger pages.
- Arguments are still passed in memory, as on Intel. Registers would be faster.
- macOS on ARM is missing. It starts only programs that are signed and use its system library, and Mote does neither.

## 3. Open questions

### Before step 0
- Whether to change the plan after the two trials. See section 7 of `STEP0.md`.

### Built one way, but not final
- **Is a borrow written `ref` or `&`?** The compiler uses `ref`. Section 4 shows both. `&` is only
  tested if step 0 shows that `ref` is a common obstacle. The longer programs exist in one spelling, the more a change costs.

### Before step 3
- **Changing a value in a contract.** `ensures` needs a way to mention the value from before.

### Later
- **Text.** `String` has no `length`, because languages disagree on what it counts. The two counting
  functions say it plainly. What people see as one character, such as some emoji, can be several to
  `countChars`. Changing between capital and small letters, and replacing text, are not covered.
- **Named constants.** There are none, because there are no globals. The compiler writes the numbers of
  its types as plain `7`, which is hard to read. A constant could be allowed without allowing globals.
- **Syntax for later features.** Tasks and bitwise operators have none yet.
- Do functions as values (closures) belong in the language? They are natural in JavaScript, but they
  can hold on to borrowed data. Not at first.
- **Checking one file of a library alone.** Paths start at the folder of the program, so `mote check shop/prices.mt`
  does not find what that file imports. For now, check the program that uses it.
- What exactly does a permission cover, and where is it written?

### Purpose and trust
These come from `AGENTIC_AI.md`.

**Purpose**
- Decided on 2027-01-01: programs for servers and edge devices first, and code by AI agents second.
- How small is small enough? There are no marks yet for size, memory and time to compile. `MEASUREMENTS.md` shows where Mote is.

**Trust**
- Who writes the contracts: a person, a second AI, or the same one with a person's approval?
- Which changes always need a person?
- Can an agent ever be trusted with more over time, and what would justify it?

**Fit**
- How well can current AIs write a language with these rules, given only a short description of it?
- Do its strict rules lead to correct programs in fewer attempts than TypeScript or Python?
- Is there a kind of task where Mote would clearly be the best choice?

## 4. `ref` or `&`

The documents write borrows as `ref` and `mut ref`. The other candidate is `&` and `&mut`, as in Rust.
Only the spelling differs: every rule in section 8 of `SYNTAX.md` stays the same. The
language will keep only one. **Recommended:** `ref`, unless step 0 shows that AIs have trouble with it
(`STEP0.md`, section 3).

| | With `ref` (current) | With `&` |
|---|---|---|
| Parameter, to read | `ref List<int> a` | `&List<int> a` |
| Parameter, to change | `mut ref List<int> a` | `&mut List<int> a` |
| Call | `f(ref a)`, `f(mut ref a)` | `f(&a)`, `f(&mut a)` |
| Loop | `for (ref Item item : items)` | `for (&Item item : items)` |
| Loop, to change | `for (mut ref Item item : items)` | `for (&mut Item item : items)` |
| `switch` | `switch (ref p)` | `switch (&p)` |
| `switch` on a map value | `switch (mut ref counts[word])` | `switch (&mut counts[word])` |
| Not a borrow: a variable that can change | `mut int x` | `mut int x` |

The program from section 2 of `SYNTAX.md`, with `&`:

```java
struct Item {
    String name;
    long cents;
    int count;
}

long total(&List<Item> items) {
    mut long sum = 0;
    for (&Item item : items) {
        sum += item.cents * item.count;
    }
    return sum;
}

void main() {
    mut List<Item> items = [];
    add(&mut items, Item { name: "pen", cents: 250, count: 2 });
    add(&mut items, Item { name: "book", cents: 1200, count: 1 });
    print("Total in cents:");
    print(total(&items));
}
```

- **For `&`:** AIs know it well from Rust, it is shorter, and `&mut` cannot be confused with `mut`.
- **For `ref`:** it is a word, so it is clearer to people who know Java or JavaScript. `&` may also bring
  back Rust habits that Mote does not have, such as `*x` or returning a borrow.
