# Mote for agentic AI: ideas and concerns

Written 2026-12-30. Serving AI agents is Mote's main purpose. This document collects the ideas and
worries behind that choice. It does not plan an implementation. Mote has a compiler now, but
**permissions, tasks and the sandbox are still ideas**, and nothing here has been tested with AIs.

## 1. The idea in one paragraph

AI agents increasingly write code, run it, look at the result and try again. Most of that code is
never read by a person. Mote is meant to be a language made for this situation: **strict enough to
catch many mistakes before running, limited enough to run code nobody has reviewed, and clear enough
that an AI can correct itself.**

The loop it should serve:

```
write --> check --> run --> verify --> accept
  ^         |        |        |
  +---------+--------+--------+   errors go back to the agent
```

## 2. What agents need from a language

| Need | Why |
|---|---|
| Mistakes found early | An error with a line number is cheaper than a wrong result found later |
| Errors a machine can act on | The agent's next attempt is only as good as the message it gets |
| Few powers by default | Generated code should not reach files or networks unless allowed |
| A short wait | The loop may run many times for one task |
| Small pieces | An agent reasons best about a little relevant code, not a lot of unrelated code |
| A way to show correctness | "It ran" is not the same as "it is right" |

## 3. Why Mote might fit

A small prototype language with the same ownership model was built before Mote. It is the best
evidence available, though it is not proof about Mote. It showed that:

- a whole program can be checked, quickly, before any of it runs
- memory and thread mistakes can be rejected, and bad arithmetic and indexes can stop the program
- programs can be useful with very few powers

It was weak where Mote must do better: starting a program was slow, only the first error was reported,
and there were no structs or real text. Section 2 of `DESIGN.md` has the details and figures.

## 4. Ideas

### 4.1 Running code directly from memory
Compile and run without creating files, so that trying an idea costs milliseconds. Types are known
in advance, so Mote would not need the guessing that JavaScript engines do. This shortens the wait;
it does not make the program itself faster. Generated code must still run in a separate process
with limits, never inside the compiler or the agent's own process.

### 4.2 Contracts
Let a function state what must be true, so that a claim can be tested automatically:

```java
long max(long a, long b)
    ensures result >= a && result >= b
    ensures result == a || result == b
```

The second line matters. Without it, a function that always returned the largest possible number
would pass. A contract can be true and still say too little.

A contract is shorter than the code, so it is also what a person can realistically review.

### 4.3 Candidates, drafts and accepted code
- A **candidate** is the current attempt. It never touches the good version.
- **Drafts** are earlier attempts and their errors, kept so that mistakes are not repeated.
- **Accepted** code passed every check. Accepting is a separate, deliberate act, and the natural
  place for a person's approval.

### 4.4 Code as connected functions, not only text
Treat a program as functions that know what they use and what uses them. An agent could ask for an
outline, view one function with the signatures it depends on, or replace one function without
disturbing its surroundings. Files remain the permanent record, because people and tools such as
git rely on them.

### 4.5 Large projects by zooming in
Project, module, function, body: each level has a short summary, and an agent opens only what it
needs. Most changes stay inside one body, so their effect on the rest is small and known.

### 4.6 Many agents at once
Each agent works in its own view. A group of changes is accepted as a whole or not at all, and is
checked again if something it relied on has changed.

### 4.7 Permissions that can be seen
Each module or library declares what it needs to reach, such as the network or one folder. What
everything it uses needs is visible too. Declaring is only asking. The approval is kept outside the
source, so an agent that edits the code cannot grant itself more.

### 4.8 Libraries as trusted building blocks
A few well-tested libraries are better than many. Every function an agent can rely on is code it
does not write and nobody has to check. An agent sees a library's outline, not its insides, and a
fingerprint reveals any change to its content.

## 5. Concerns

### 5.1 Safety
- **The checker is not a sandbox.** Its rules will be tested, not proven. A mistake in the compiler
  or the runtime could let harmful code through, so it must never be the only wall.
- **Valid code can still do harm.** It can run forever, use all the memory or start too many
  threads. Limits must come from outside the program.
- **Every new power weakens the main argument.** Files, networking, calls to C code and direct
  memory access are useful, and each one weakens what makes Mote safe. Calls to C and direct memory
  access are therefore ruled out for ordinary programs.
- **Native code has no wall of its own.** WebAssembly runs inside a sandbox by design. Mote compiles
  to machine code, so the operating system has to provide that wall.
- **Permission does not mean good use.** Code allowed to read a file and use the network can send
  that file away. Combinations matter more than single permissions.
- **Output is a channel too.** A program that can only print can still print something private.

### 5.2 Correctness
- **Compiling is not being right.** Mote cannot notice that a price should be multiplied by 6
  instead of 5.
- **An agent can agree with itself.** If the same AI writes the code, the tests and the contracts,
  one misunderstanding can pass all three.
- **An agent can aim at the check instead of the goal**, by weakening a contract, deleting a test
  or handling only the tested cases. Changes to checks deserve more attention than changes to code.
- **Good test results create false confidence.** Thousands of passing inputs are evidence, not
  proof.

### 5.3 Trust and manipulation
- **Text can carry instructions.** Comments, library descriptions and error messages are read by
  the agent. A hostile library could use them to steer it.
- **Libraries are a common way in for harmful code.** A formatting library that suddenly wants the
  network should be treated as suspicious.
- **Responsibility must stay clear.** For any accepted change, it should be possible to see who or
  what wrote it, what was checked, and who approved it.

### 5.4 People
- **Agents produce more than people can review.** If approval becomes a habit of clicking "yes", it
  protects nobody. People should be asked rarely, about things that matter.
- **Understanding can be lost.** A project that works but that nobody understands is a risk, even
  when every check passes.

### 5.5 Practicality
- **AIs do not know Mote.** They have learned from huge amounts of Python and JavaScript, and none
  of this language. Syntax like Java and JavaScript helps, but the ownership rules will cause
  mistakes. This may be the largest obstacle to the whole idea.
- **Strictness has a price.** Each rejected attempt costs time and money. If agents get stuck on
  ownership rules, strictness becomes a disadvantage.
- **There is no ecosystem.** Python wins many tasks simply because the library already exists.
- **A language can be too small.** Awkward code is where agents make mistakes. Mote needs structs
  and real text from its first version.
- **Memory alone is fragile.** Work kept only in memory disappears in a crash, along with its cost.

### 5.6 Is a new language needed?
This should be answered honestly before much is built. Existing languages can run in a restricted
environment such as WebAssembly or a container, and TypeScript or Rust already find many mistakes
early. Mote has to offer something that combination does not. The strongest candidates are
permissions that are part of the language, contracts that are always checked, and one small set of
rules designed for this loop from the start. A cheaper rival should be taken seriously: a library
and a strict checker for TypeScript or Rust, which AIs already know.

## 6. Principles to hold on to

1. **Unverified code never touches the good version.**
2. **No power by default.** Every permission is asked for, visible and granted by someone else.
3. **Several walls, not one.** The language, a separate process with limits, and the operating
   system each assume that the others may fail.
4. **Whoever writes the code should not be the only one who defines "correct".**
5. **An error message is part of the language.** It should say what is wrong, where, and what rule
   was broken.
6. **Files and history remain the permanent record.**
7. **Prefer small and strict.** A feature that makes code harder to check needs a strong reason.

## 7. What would show that the idea works

The central claim is: **an agent using Mote reaches a correct, safe program with less effort than
one using an existing language.** These would test it:

| Question | Evidence for | Evidence against |
|---|---|---|
| Can AIs write it? | Most small tasks succeed within a few attempts | Agents repeatedly get stuck on the same rules |
| Do early errors help? | Fewer wrong programs are accepted than with Python or TypeScript | The same number, just later |
| Are the limits real? | Deliberate attempts to escape fail | Any success |
| Do contracts find mistakes? | They catch errors that ordinary tests miss | Agents write contracts that say nothing |

The first question can be tested before Mote exists. The prototype has nearly the same ownership
rules, so it can stand in for Mote. The test would not be exact, because the prototype lacks
structs, enums and text, but a poor answer would change everything else in this document. The
question about contracts can be tested early too, by trying contracts written by AIs on programs known
to be wrong. Both are part of step 0 in `ROADMAP.md`, and `STEP0.md` has the plan.

## Related

- `DESIGN.md`: what is decided about Mote, the proposed design, and the reasons.
- `ROADMAP.md`: the order of work, and the open questions, including those about purpose and trust.
