# Step 0: can AIs write Mote, and does it help them?

Written 2026-12-31. The plan in sections 1 to 5 was agreed before the first run. **Two trials have been run**, and section
6 has their results: AIs write correct Mote, but need more tokens for it than for other languages. Section 7 says what should
change because of that. The programs and all results are in `tests/ai/`.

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

**A trial comes first**, with tasks that are not used again. It finds mistakes in the test program, measures the cost, and
shows whether the tasks are too easy. After it, the new estimate is agreed before part A starts.

The runs use a Claude subscription and not the API, so they cost no extra money, but they use up its limits for 5
hours and for a week. The program stops when 80% of either is used, never goes on to paid extra use, and can continue later.
Costs below are what the API would have charged. They are limited to $20 for the trials and $200 in total. The
first guess was $12 for the trial, $92 for part A and $28 for part B.

```sh
docker build -t mote-ai -f tests/ai/Dockerfile .   # the container with the four languages
python3 tests/ai/agree.py trial --check            # both solutions of each task still agree
python3 tests/ai/perform.py trial --fake           # try the program without an AI
python3 tests/ai/perform.py trial                  # the real runs, which use the subscription
python3 tests/ai/report.py trial                   # the results as tables
```

## 6. Results of the trials

One run for each task, language and model. **Trial 1** had 8 tasks of about 50 to 100 lines. All were accepted, so they
were too easy. **Trial 2** had 3 much larger ones of about 250 to 600 lines: an interpreter for a small language, a
spreadsheet whose formulas follow moved rows, and a file system with `undo`.

| | Mote | Rust | Python | TypeScript |
|---|---|---|---|---|
| Solved, of 33 | **33** | 33 | 31 | 32 |
| Solved at the first attempt | 28 | 31 | 29 | 32 |
| Programs with a silent mistake | 0 | 0 | 1 | 1 |

| Tokens of output for each run, thinking included | Mote | Rust | Python | TypeScript |
|---|---|---|---|---|
| Trial 1, Opus | 2,027 | 1,380 | 854 | 1,009 |
| Trial 1, Sonnet | 2,878 | 1,497 | 924 | 928 |
| Trial 1, Haiku | 10,378 | 3,411 | 1,890 | 2,593 |
| Trial 2, Opus | 19,639 | 7,403 | 8,302 | 6,116 |
| Trial 2, Sonnet | 28,588 | 9,248 | 5,330 | 6,476 |
| Trial 2, Haiku | 75,078 | 37,149 | 21,673 | 30,368 |

**What this shows:**
- **AIs can write Mote from its description alone.** Even the smallest model wrote an interpreter and a spreadsheet of
  several hundred lines without a mistake in the hidden tests.
- **Ownership was no obstacle.** No attempt failed because of a move or a borrow. Six attempts in Mote failed: three forgot
  `mut` on a variable, one left out braces, one was written in Python, and one had no program. Whether a forgotten
  `mut` counts as ownership was not settled beforehand. If it does, it is half of them.
- **Mote is expensive to write.** It needs 1.5 to 3 times as many tokens as Rust, and more than that against Python. Most
  of this is thinking, and not the program: for Sonnet in trial 2, 21,774 tokens of thinking against 2,552 for Rust.
- **The main claim is still open.** Fewer silent mistakes in Mote would support it, but 0 against 1 is chance.

**What it does not show:** 11 tasks are few. They were written by the same AI that works on the compiler, and each described
its rules exactly. Large projects, changes to existing programs and AIs of other companies were not tried.

**Corrected during the trials:** one example of the interpreter broke the rules of its own task, and both stored solutions crashed
on it. The runs of that task were thrown away and repeated, and `agree.py` now refuses such a case. All runs
together would have cost about $7, and the trial of 8 tasks $2.14 instead of the $12 that was guessed.

## 7. Recommended change

**Do not run part A as planned.** Its 720 runs would mostly show that every language solves every task. Instead:

1. **Part B next**, because contracts are the claim that is still open. It needs about 20 tasks: the 11 from the trials
   and 9 more from the table in section 2. AIs made only two silent mistakes in 132 runs, so nearly all wrong
   programs must be made by changing correct ones, and the result must say so. Cost: about $10.
2. **Then make Mote cheaper to write.** Repeat trial 2 with Sonnet after each change, such as a shorter description, one
   with more complete programs, or functions that were missing. **Goal:** no more than 1.5 times the tokens of Rust. Cost: about
   $1 for each repeat.
3. **Later, changes to existing programs.** Agents mostly change code that exists, and strict rules should help most
   there. This needs the same larger program in each language, so it is more work to prepare.
