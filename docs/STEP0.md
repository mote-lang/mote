# Step 0: can AIs write a language like this?

Draft, written 2026-12-30. **Nothing has been run yet.** This is the test described as step 0 in
`DESIGN.md`. Its purpose is to find out, before a compiler is built, whether ownership and an
unfamiliar language stop AIs from writing correct programs.

## 1. Two parts

Mote cannot run yet, so no single test answers everything.

| Part | Uses | Shows | Cannot show |
|---|---|---|---|
| **A. Ownership** | The prototype language, which has a working compiler and the same ownership model | Whether AIs can satisfy the ownership rules and get right answers | Anything about Mote's structs, enums, text or maps |
| **B. Syntax** | `SYNTAX.md` and a parser built from its grammar | Whether AIs write Mote's syntax, and which old habits return | Whether the programs are correct |

Part A decides whether to go on. Part B improves the syntax and the error messages.

## 2. Part A: ownership

The prototype is a small language built before Mote. Its compiler is kept outside this repository.

**Languages:** the prototype, Rust, Python and TypeScript. Rust matters most, because AIs know it
well and it also has ownership.

**Each run:**
1. The AI gets the task. For the prototype, it also gets a short description of the language with
   examples.
2. It writes a program, which is compiled and run on the visible examples.
3. If anything fails, it sees the error and tries again, up to 5 attempts in total.
4. When it says it is done, the hidden tests decide whether it is right. It never sees them.

**Size:** 12 tasks, 4 languages and 5 repeats make 240 runs for each AI model. Use the same model,
settings and wording of the task throughout.

**Safety:** all generated programs run in a container without network access, with limits on time
and memory. This includes the prototype ones.

### Tasks

All of them use only whole numbers and lists, because the prototype has nothing else. Reading
numbers from the input is provided in every language, so that it is not part of the test.

| | Ownership matters little | | Ownership matters more |
|---|---|---|---|
| 1 | Sum of the even numbers | 7 | Sort a list, then print both the original and the sorted one |
| 2 | Largest and second largest different values | 8 | Merge two sorted lists into a new one, then print all three |
| 3 | Primes up to N | 9 | Reverse a list in place through a separate function |
| 4 | Position of a value by binary search | 10 | Fill a table of counts through a function, then find the highest |
| 5 | Longest run of increasing numbers | 11 | Multiply two matrices stored as lists, then reuse one of them |
| 6 | Greatest common divisor of a list | 12 | Add up two halves of a list in two tasks, then combine them |

Each needs about three visible examples and ten hidden tests. The hidden ones should include an
empty list, a single item, repeated values, negative numbers and values large enough to overflow,
wherever the task allows them. The expected answer for each, including overflow, is written down in
advance.

### What to record

- **Solved:** correct on all hidden tests, within 5 attempts
- **Attempts needed**
- **Wrong but accepted:** the AI said it was done, but the hidden tests fail. Strictness is meant to
  reduce this number.
- **Cause of each failed attempt:** ownership, types, syntax, run-time check or wrong logic
- **Text used**, in tokens, since each attempt costs money

## 3. Part A: the pass mark

Proposed, and to be agreed **before** the first run:

1. Prototype programs are solved in at least **80%** of runs.
2. The prototype is no more than **20 points** behind Rust.
3. Ownership causes fewer than **half** of the prototype's failed attempts.

| Result | What to do |
|---|---|
| All three hold | Go on to step 1 |
| The prototype fails and Rust does well | The language is unfamiliar. Improve the description and errors, then repeat once |
| The prototype and Rust both fail, mainly on ownership | Change the ownership decision before building |
| All languages fail | The tasks are too hard. Fix the test, not the language |
| Python or TypeScript do as well, with as few wrong but accepted programs | Strictness is not helping. Question whether Mote is needed |

**Do not read too much into it.** With 60 runs for each language, a difference of less than about 20
points could be chance. Simple tasks also say little about large projects.

## 4. Part B: syntax

Give the AI `SYNTAX.md` and six tasks that need the rest of the language:

1. Total the price of a list of items (structs, lists)
2. Count how often each word occurs (maps, text)
3. Area of several kinds of shape (enums, `switch`, `double`)
4. Read lines such as `pen,250,2` and report the bad ones (`Result`, `split`)
5. Look up customers and their orders (maps, structs, `Option`)
6. Walk a tree of folders and add up the sizes (a struct holding a list of itself)

A parser checks each program and returns its errors, for up to 3 attempts.

- **Goal:** at least 90% parse within 2 attempts.
- **Record every habit** from another language that appears. A common one deserves its own error
  message, or a change to the syntax.
- **Read a sample by hand** for ownership and type mistakes, which the parser cannot see.

## 5. Before it can run

- Agree the tasks and the pass mark
- Choose the AI models, and a limit on what the test may cost
- Write the description of the prototype, the examples and the hidden tests
- Write the parser and the program that performs the runs
