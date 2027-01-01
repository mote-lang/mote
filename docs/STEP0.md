# Step 0: can AIs write Mote, and does it help them?

Draft 2, written 2026-12-31. **Nothing has been run yet.** The first draft was made before Mote could run, and used
another language in its place. Mote can now be tested itself, so this plan replaces it.

## 1. What the test should answer

| Part | Question | Compared with |
|---|---|---|
| **A. Writing programs** | Can AIs write correct Mote with only its description, and are fewer wrong programs accepted? | Rust, Python and TypeScript |
| **B. Contracts** | Does a contract catch more wrong programs than tests written by the same AI? | The AI's own tests |

It does not test permissions, which do not exist yet, or large projects.

**The test is unequal on purpose.** AIs have seen a great deal of Rust, Python and TypeScript, and no Mote. They
get the whole of `SYNTAX.md` with each Mote task, and nothing for the others. This is how Mote would really be used.

## 2. Part A: writing programs

**Each run:**
1. The AI gets one task with three examples of input and output. It answers with a complete program in one file.
2. The program is compiled and tried on the three examples.
3. If anything fails, the AI sees the error and tries again, up to 5 attempts in total.
4. When the examples pass, the program is **accepted**. Ten hidden tests then decide whether it is right. The AI never
   sees them.

**Size:** 30 tasks, 4 languages and 2 repeats make 240 runs for each AI model. Every run uses the same wording and
settings. Each language may use its standard library and nothing else.

**Models:** `claude-opus-5-5`, `claude-sonnet-5-5` and `claude-haiku-5-5`, all with `medium` effort. A strong model may
solve nearly everything in every language, which shows nothing. The smaller ones leave more room for a difference.
All three come from one company, so the result may not hold for other AIs.

**Safety:** all generated programs run in a container without network access, with limits on time and memory.

### Tasks

All read text from the input and print text.

| | Calculation | | Lists that are shared and changed | | Text and records |
|---|---|---|---|---|---|
| 1 | Days between two dates | 11 | Apply changes to a list, then undo the last K | 21 | Total of an invoice, with the bad lines reported |
| 2 | Fewest coins that make an amount | 12 | A queue by priority, kept as a heap | 22 | The most frequent words, ties in alphabetical order |
| 3 | Shortest path through a grid with walls | 13 | Merge sort that also counts exchanged pairs | 23 | Read CSV with quoted fields |
| 4 | Longest common part of two lists, and the part itself | 14 | Multiply two matrices, then use both again | 24 | Customers and their orders, with unknown customers reported |
| 5 | Calculate `2 * (3 + 4)` with the usual order | 15 | Join groups, and answer which are connected | 25 | Sizes of folders in a tree, from a list of paths |
| 6 | Solve a 9 by 9 sudoku | 16 | Game of Life for N steps | 26 | Stock levels after deliveries and sales, counting refused ones |
| 7 | Place N queens | 17 | A cache that drops what was used longest ago | 27 | Break text into lines of a given width |
| 8 | Add and multiply very long numbers | 18 | Order of jobs that depend on each other, or the circle | 28 | Run a small list of instructions with jumps |
| 9 | Largest total within a weight limit | 19 | Sort records by two rules, keeping ties in order | 29 | Combine opening hours that overlap |
| 10 | Sum and product that may not fit in 64 bits | 20 | Move items between several lists, then print all | 30 | Compare two versions of a text line by line |

- **Hidden tests** include empty input, one item, repeated values, negative numbers and bad lines, where the task allows
  them. Two separate solutions, in different languages, must agree on every expected answer before the first run.
- **Overflow:** task 10 says that a result outside 64 bits must stop the program with an error. In every other task, all
  steps stay below 2^53, so that no language fails only because of the size of its numbers. Rust is built with overflow
  checks.
- **The exact wording and all tests are committed before the first paid run**, and not changed after it.

### What to record

- **Solved:** accepted, and right on all hidden tests
- **Silent mistakes:** accepted, but a hidden test got a wrong answer and no error. Strictness is meant to reduce these
- **Stopped:** accepted, but a hidden test ended with an error
- **Attempts** used, and **tokens**, since each attempt costs money
- **Cause of each failed attempt:** syntax, unknown function, types, ownership, stopped while running, or wrong answer. For
  Mote and Rust, the code of the error decides this, and not a person

## 3. Pass marks for part A

Proposed, and to be agreed **before** the first run. They are applied to Opus and to Sonnet separately, and both must
pass. Haiku is reported, but does not decide.

1. Mote solves no more than **20 points** less than Rust.
2. Ownership causes fewer than **half** of Mote's failed attempts.

**The first row that fits decides:**

| | Result | What to do |
|---|---|---|
| 1 | Rust solves less than 80% | The tasks are too hard. Replace some and repeat |
| 2 | Mark 2 is missed | Improve the errors and the description, and repeat Mote once. If it is missed again, copy values by default instead of moving them |
| 3 | Only mark 1 is missed | Improve the errors, the description and the library, and repeat Mote once. If it is missed again, stop adding features and decide whether Mote should go on |
| 4 | Both hold | AIs can write Mote. Go on |

**Whether Mote is better** is a different question from whether it passes. That needs fewer silent mistakes than Python and
TypeScript. If there is no difference, the strict rules have not shown their value, and Mote's case rests on contracts and
permissions. We then say so in the README.

**Do not read too much into it.** Two runs of one task tend to succeed or fail together, so there are 30 independent
results for each language and not 60. A difference of less than about 20 points could be chance.

**`ref` or `&`?** The first draft tested both. That needs a second compiler, so `ref` stays for now. If a missing or wrong
`ref` is the most common cause of failed attempts, and the error does not repair it in the next attempt, test `&` then.

## 4. Part B: contracts

1. **Collect programs.** Take every program from part A with a silent mistake, in any language. Add wrong ones made by
   changing one detail in correct programs, such as `<` to `<=`, until there are 100 from at least 15 tasks. Add 100
   correct ones. Report real and made mistakes separately, because made ones may be easier to catch.
2. **Write the checks.** The AI sees only the task, never a program. In separate runs it writes either ten tests, each an
   input with its expected answer, or a contract in Mote: `requires` and `ensures` lines, and any functions they need,
   for a `solve` function whose parameters and result are given. It may repair what does not compile, as in part A.
   30 tasks, 2 kinds and 2 repeats make 120 runs for each model.
3. **Try each check on every program of its task.** The test program puts the answer of the collected program into `solve`,
   so a contract can judge programs in any language. A small trial showed that this works.

| | Inputs | Shows |
|---|---|---|
| **Own tests** | The ten that the AI wrote | What agents can already do in any language |
| **Contract, same inputs** | The same ten | Whether stating a rule beats stating an answer |
| **Contract, random inputs** | 100 random ones that the task allows | What contracts add, since tests need an expected answer for each input |

**Proposed pass mark:** contracts with random inputs catch at least **15 points** more of the wrong programs than own
tests, and reject no more than **5%** of the correct ones. The lead must remain without the three tasks that help
contracts most. If the mark is missed, permissions and the sandbox become Mote's main case, and come next.

This does not show whether contracts help an agent correct itself while it works. That needs a later test.

## 5. Order and cost

| | Runs | Opus | Sonnet | Haiku | Together |
|---|---|---|---|---|---|
| **Trial:** 8 other tasks, once in each language | 96 | $8 | $4 | $0.20 | **$12** |
| **Part A** | 720 | $60 | $30 | $1.60 | **$92** |
| **Part B** | 360 | $18 | $9 | $0.50 | **$28** |
| Together | 1176 | $86 | $43 | $2.30 | **about $132** |

Repeating Mote once after improvements would add about $23.

**The trial comes first**, because the numbers above are guesses: 5,000 tokens of output for each attempt, two attempts
for each run of part A, and fewer for part B. The trial measures them. It also shows whether the tasks are too easy, and
finds mistakes in the test program. Its tasks are not used again, so Mote's description may be improved after it. Real
costs could be twice the guess.

**Limits:** the program that performs the runs counts what it spends. It stops at **$20** for the trial and **$200** in
total. After the trial, the new estimate is agreed before part A starts.

Prices for a million tokens, as listed on 2026-11-03: Opus $4 in and $20 out, Sonnet $2 and $10, Haiku $0.10 and $0.50.
`SYNTAX.md` is about 13,000 tokens, but reading it again from the cache costs less than one cent for each attempt.

## 6. Before it can run

**To agree:**
- the tasks, the pass marks and the decisions in sections 3 and 4
- the models and the limits on cost

**To build, without cost:**
- the wording, examples, hidden tests and two solutions for 30 tasks, and for 8 in the trial
- the container with Mote, Rust, Python and TypeScript
- the program that performs the runs, tried first with fixed answers in place of an AI
- for part B, the `solve` functions and the random inputs

All of it goes into this repository, with every program that the AIs write, so that others can check the result.
