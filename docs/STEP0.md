# Step 0: can AIs write a language like this, and does it help?

Draft, written 2026-12-30. **Nothing has been run yet**, and the compiler was built without waiting for
it. The test is still worth doing. Mote can now run its own programs, so parts A and B could use Mote
itself instead of the prototype and a parser: revise this plan before running it.

This is the test described as step 0 in
`ROADMAP.md`. Its purpose is to find out, before a compiler is built, whether ownership and an
unfamiliar language stop AIs from writing correct programs, and whether Mote's main promise is worth
that trouble.

## 1. Three parts

This was planned when Mote could not run, so no single test answers everything.

| Part | Uses | Shows | Cannot show |
|---|---|---|---|
| **A. Ownership** | The prototype language, which has a working compiler and the same ownership model | Whether AIs can satisfy the ownership rules and get right answers | Anything about Mote's structs, enums, text or maps |
| **B. Syntax** | `SYNTAX.md` and a parser built from its grammar | Whether AIs write Mote's syntax, and which old habits return | Whether the programs are correct |
| **C. Contracts** | Contracts written in TypeScript, tried on wrong programs from part A | Whether contracts catch mistakes that an AI's own tests miss | Whether Mote's own contracts would be as easy to write, or help an agent correct itself |

Part A asks whether AIs can cope with Mote. Part C asks whether one of its main claims helps them.
**Both must give a good answer before step 1.** Part B improves the syntax and the error messages.

## 2. Part A: ownership

The prototype is a small language built before Mote. Its compiler is kept outside this repository.

**Languages:** the prototype, Rust, Python and TypeScript. Rust matters most, because AIs know it
well and it also has ownership. Trouble in the prototype but not in Rust points to an unfamiliar
language, which better descriptions and errors can improve. Trouble in both points to ownership itself.

**Each run:**
1. The AI gets the task. For the prototype, it also gets a short description of the language with
   examples.
2. It writes a program, which is compiled and run on the visible examples.
3. If anything fails, it sees the error and tries again, up to 5 attempts in total.
4. When it says it is done, the hidden tests decide whether it is right. It never sees them.

**Size:** 30 tasks, 4 languages and 2 repeats make 240 runs for each AI model. Many tasks with few
repeats say more than the reverse, because repeats of one task tend to succeed or fail together. Use
the same model, settings and wording of the task throughout.

**Safety:** all generated programs run in a container without network access, with limits on time
and memory. This includes the prototype ones.

### Tasks

All of them use only whole numbers and lists, because the prototype has nothing else. Reading
numbers from the input is provided in every language, so that it is not part of the test.

| | Ownership matters little | | Ownership matters more |
|---|---|---|---|
| 1 | Sum of the even numbers | 16 | Sort a list, then print both the original and the sorted one |
| 2 | Largest and second largest different values | 17 | Merge two sorted lists into a new one, then print all three |
| 3 | Primes up to N | 18 | Reverse a list in place through a separate function |
| 4 | Position of a value by binary search | 19 | Fill a table of counts through a function, then find the highest |
| 5 | Longest run of increasing numbers | 20 | Multiply two matrices stored as lists, then reuse one of them |
| 6 | Greatest common divisor of a list | 21 | Add up two halves of a list in two tasks, then combine them |
| 7 | Days between two dates | 22 | Rotate a list by K places through a function, then print both |
| 8 | Result of a postfix calculation coded as numbers | 23 | Remove repeated values through a function, then compare with the original |
| 9 | Largest sum of neighbouring numbers | 24 | Apply a series of changes to a list, then undo the last K |
| 10 | Fewest coins that make an amount | 25 | Keep a heap in a list, with functions for adding and removing |
| 11 | Digits of a number in another base | 26 | Merge sort, with separate functions for splitting and merging |
| 12 | Length of the longest common subsequence | 27 | Exchange the contents of two lists through a function |
| 13 | Shortest path through a grid with walls | 28 | Build running totals once, then answer several questions from them |
| 14 | Next state of a grid in the Game of Life | 29 | Add two very long numbers stored as digits, then print all three |
| 15 | Final balance after deposits and withdrawals, counting refused ones | 30 | Sort four parts of a list in four tasks, then merge them |

Each needs about three visible examples and ten hidden tests. The hidden ones should include an
empty list, a single item, repeated values, negative numbers and values large enough to overflow,
wherever the task allows them. The expected answer for each is written down in advance.

**Overflow must mean the same in every language.** Left alone, Python never overflows, TypeScript
loses precision, and Rust depends on its build settings. So:

- Every task says: if the answer does not fit the prototype's whole-number type, stop with an error
  instead of printing a number. The hidden tests accept any error exit.
- Rust is built with overflow checks on.
- No test has a step that overflows on the way to an answer that fits.

**Try the tasks first.** Run each once in Python. If nearly all are solved at the first attempt, the
tasks are too easy to show a difference, so replace some with harder ones. Do this before the real
runs, never after seeing their results.

### What to record

- **Solved:** correct on all hidden tests, within 5 attempts
- **Attempts needed**
- **Wrong but accepted:** the AI said it was done, but the hidden tests fail. Strictness is meant to
  reduce this number.
- **Cause of each failed attempt:** ownership, types, syntax, run-time check or wrong logic
- **Text used**, in tokens, since each attempt costs money

## 3. Part A: the pass mark

Proposed, and to be agreed **before** the first run:

1. The prototype is no more than **20 points** behind Rust.
2. Ownership causes fewer than **half** of the prototype's failed attempts.

The prototype is judged against Rust and not against a fixed score, because a fixed score would mostly
measure how hard the tasks are. Rust itself must solve at least 80%, or the tasks are unsuitable.
Read the table from the top. **The first row that fits decides**, so two rows can never apply at once.

| | Result | What to do |
|---|---|---|
| 1 | Rust solves less than 80%, and ownership causes most failed attempts in both Rust and the prototype | Change the ownership decision before building |
| 2 | Rust solves less than 80% for any other reason | The tasks are too hard. Replace some and repeat: fix the test, not the language |
| 3 | The prototype misses either mark | Improve the description and errors, then repeat once. If it misses again, change the ownership decision if ownership is the main cause, and otherwise stop |
| 4 | Both marks hold | AIs can cope. Part C decides whether to go on |

Python or TypeScript may do as well as the prototype, with as few wrong but accepted programs. That
does not fail part A, but it means strictness alone has not helped. Mote's case then rests on
contracts and permissions, which makes part C matter more.

**Do not read too much into it.** Compare languages task by task, and count tasks and not runs: there
are 30 independent results for each language, not 60. A difference of less than about 20 points
could be chance. If the prototype lands close to a mark, add tasks before deciding. Simple tasks also
say little about large projects.

## 4. Part B: syntax

Give the AI `SYNTAX.md` and six tasks that need the rest of the language:

1. Total the price of a list of items (structs, lists)
2. Count how often each word occurs (maps, text)
3. Area of several kinds of shape (enums, `switch`, `double`)
4. Read lines such as `pen,250,2` and report the bad ones (`Result`, `split`)
5. Look up customers and their orders (maps, structs, `Option`)
6. Walk a tree of folders and add up the sizes (a struct holding a list of itself)

A parser checks each program and returns its errors, for up to 3 attempts. It also compares each call
with the function's declaration, to see that `ref` and `mut ref` are where they belong. Forgetting one
is probably the most common mistake, and it still parses. `print` is left out, because whether it needs
`ref` depends on the type. Calling a
function that does not exist is reported too. Below, a program is **accepted** if none of this is wrong.

**Two spellings of a borrow.** Run every task with `ref` / `mut ref` and with `&` / `&mut`, 5 times each,
which makes 60 runs. Each AI gets a version of `SYNTAX.md` in one spelling, and a parser that accepts
only that one.

- **Goal:** at least 90% are accepted within 2 attempts, with the spelling that is chosen. The third attempt
  only shows whether the errors help.
- **Choosing the spelling:** `&` replaces `ref` only if at least 15 points more of its programs are
  accepted at the first attempt. Anything closer could be chance, and then `ref` stays. This mark is
  proposed, and to be agreed before the first run.
- **Record every habit** from another language that appears. A common one deserves its own error
  message, or a change to the syntax.
- **Read a sample by hand** for type mistakes and use after a move, which the parser cannot see.

## 5. Part C: contracts

Contracts are one of Mote's main claims, and they can be tested without Mote. The question is: **does a
contract catch more wrong programs than tests written by the same AI?**

1. **Collect programs.** Take every wrong but accepted program from part A, in any language, and as many
   correct ones for the same tasks. At least 100 wrong ones are needed, from at least 15 tasks. If there
   are fewer, make more by changing one detail in correct programs, such as `<` to `<=`. Report those
   separately, because they may be easier to catch than real mistakes.
2. **Write the checks.** The AI sees only the task, never a program. In separate runs it writes either
   ten tests, each an input with its expected answer, or a contract in TypeScript: what must be true of
   the input, and of the answer for that input. With 30 tasks and 2 repeats, this makes 120 short runs.
3. **Try every check on every program for its task**, and count what is caught:

| | Inputs | Shows |
|---|---|---|
| **Own tests** | The ten the AI wrote | What agents can already do in any language |
| **Contract, same inputs** | The same ten | Whether stating a rule beats stating an answer |
| **Contract, random inputs** | 100 random ones that the task allows | What contracts add, since tests need an expected answer for each input |

A check also fails if it rejects a correct program, so record how often that happens.

**Proposed pass mark**, also to be agreed before the first run: contracts with random inputs catch at
least **15 points** more of the wrong programs than own tests, and reject no more than **5%** of the
correct ones. The lead must remain when the three tasks that help contracts most are left out.
Otherwise it rests on too few tasks, so add more.

| Result | What to do |
|---|---|
| The mark is met | If part A passed too, go on to step 1 |
| It is missed | Mote's case rests on permissions and the sandbox. Compare it honestly with sandboxed TypeScript before building anything. If Mote goes on, permissions come before self-hosting |

Also read a sample of the contracts by hand. Some will be true but say nothing, and how many do is
worth knowing. This part does not show whether contracts help an agent correct itself while it works.
Step 3 tests that with Mote.

## 6. Before it can run

- Agree the tasks, both pass marks and the mark for choosing `ref` or `&`
- Choose the AI models, and a limit on what the test may cost
- Write the description of the prototype, the examples and the hidden tests
- Write the random inputs for part C, and the program that tries contracts and tests on programs
- Write the two versions of `SYNTAX.md` for part B
- Write the program that performs the runs

The parser for part B was written, in the C compiler that is now deleted. Commit `7ce64eb` still has it:
`build/mote-seed --check --syntax-only`, with `--ampersand` for the other spelling.
