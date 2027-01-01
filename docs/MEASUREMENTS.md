# Mote: measurements

Measured 2027-01-01 with `make bench`, which repeats everything in a Linux container and prints the tables below. `tests/bench/`
has the programs. They show how near Mote is to its goals in `DESIGN.md`: small programs, little memory and fast compiling.

## 1. What they show

| Goal | Result |
|---|---|
| **Small programs** | **Reached for small ones.** 14 to 26 KB with nothing else needed, which is less than the smallest C. The smallest Rust is 15 to 25 times larger, and the smallest Go 60 to 105 times. But 1,000 functions take 217 KB, and only 97 KB in C: **Mote's machine code is still about twice as long as it could be** |
| **Little memory** | **Mixed.** 48 KB for the smallest program, close to C. But `words` needs 2.5 times the memory of the small Rust program and 6 times that of the small C one |
| **Fast compiling** | **Reached.** About as fast as C for small programs, and faster than Rust and Go. 1,000 functions take 0.25 seconds, half of what Go needs, and the compiler needs much less memory than all others: 25 MB there, where Go needs 90 |
| **Fast programs** | **The weakest point**, though not one of the goals. Mote is 2 to 5 times slower than the fastest in the three programs that do real work |

## 2. What should get better

1. **Faster and shorter machine code.** Only five values of a function are kept in registers, small functions are never
   copied into their callers, many values are copied once more than needed, and numbers of 32 bits are made 64 bits wide after
   each calculation. Which of these costs most is not measured.
2. **Memory for text.** `words` keeps all its input, then a list of its lines and a copy of every word. A `split` that lends its
   parts, or reading line by line, would avoid most of that. A server needs the second one anyway.
3. **Lists that grow.** `primes` needs 35 MB instead of 20, because a full list doubles its space. A way to
   ask for the space at once would avoid it.

The causes come from reading the code, and how much each one costs was not measured.

### What was changed since the first measurement
Both on 2027-01-01, a few hours apart:

| | `hello` | 1,000 functions |
|---|---|---|
| Size on Linux, before and after | 24 and 14 KB | 308 and 217 KB |
| Time to compile, before and after | 51 and 43 ms | 473 and 249 ms |

- Jumps over a short distance take 2 bytes instead of 5 or 6, and those to the next instruction are left out.
- Registers are saved with `push` and `pop`, and the code that stops a program is shared within a function.
- On Linux, nothing is between the parts of the file. On macOS each part still starts at a new page of 4 KB.
- `bin/mote` starts the compiler once, which looks for mistakes and makes the program. Before, it did so twice.

The programs did not become faster.

## 3. How it was measured

| Program | Does |
|---|---|
| `hello` | prints one line |
| `primes` | finds the primes below 20 million with a list of flags |
| `words` | counts the words in about 6 MB of text, and sorts them |
| `trees` | makes and frees 20 trees of 262,143 nodes |
| `large` | 1,000 short functions that are made by the script, to see how compiling grows |

- **Settings:** the usual ones of each language, and for "small" the smallest file that needs nothing else on the system: `musl`
  for C and Rust, and no names for debugging in Go.
- **Times** are the middle one of 7. Go and Rust had their own libraries compiled already, as after the first use.
- **Memory** is what the system counts for the program when it ends. For C and Rust with the usual settings it includes the C
  library, which several programs can share.

**Not equal everywhere:**
- Mote stops when a number overflows, while Rust and Go do not with these settings. C checks nothing, and is not memory safe.
- The usual Rust file holds names for debugging. Without them it is much smaller, but still far larger than Mote's.
- C takes 9 seconds for `large` because it copies all 1,000 functions into `main`. Real programs seldom look like that.
- The computer had other work to do, so differences of less than about 20% mean nothing.
- Five small programs are few, and none of them is a server.

## 4. Results

- gcc (Debian 12.2.0-14+deb12u1) 12.2.0
- rustc 1.101.0 (4fe83d837 2026-12-22)
- go version go1.27.5 linux/amd64
- mote 0.4.0

**Size of the program, in KB (* needs the C library of the system)**

| | hello | primes | words | trees | large |
|---|---|---|---|---|---|
| Mote | 14 | 15 | 26 | 15 | 217 |
| C | 16* | 16* | 16* | 20* | 196* |
| C, small | 17 | 33 | 58 | 33 | 97 |
| Rust | 4,499* | 4,500* | 4,541* | 4,501* | 4,499* |
| Rust, small | 365 | 373 | 389 | 373 | 373 |
| Go | 2,287 | 2,292 | 2,335 | 2,292 | 2,618 |
| Go, small | 1,476 | 1,480 | 1,508 | 1,480 | 1,708 |

**Most memory while running, in KB**

| | hello | primes | words | trees | large |
|---|---|---|---|---|---|
| Mote | 48 | 34,832 | 23,668 | 8,236 | 244 |
| C | 1,244 | 20,884 | 5,888 | 9,560 | 1,568 |
| C, small | 32 | 19,456 | 3,652 | 8,800 | 116 |
| Rust | 1,836 | 21,232 | 10,920 | 18,196 | 1,920 |
| Rust, small | 280 | 19,624 | 9,412 | 17,832 | 292 |
| Go | 2,028 | 21,888 | 8,504 | 11,800 | 2,240 |
| Go, small | 1,968 | 21,784 | 8,620 | 11,848 | 2,244 |

**Time to compile, in milliseconds**

| | hello | primes | words | trees | large |
|---|---|---|---|---|---|
| Mote | 43 | 43 | 56 | 44 | 249 |
| C | 38 | 46 | 66 | 157 | 9,342 |
| C, small | 26 | 33 | 51 | 37 | 3,638 |
| Rust | 76 | 101 | 324 | 95 | 2,609 |
| Rust, small | 2,518 | 2,569 | 2,859 | 2,653 | 4,300 |
| Go | 247 | 213 | 226 | 255 | 566 |
| Go, small | 176 | 183 | 191 | 190 | 485 |

**Most memory of one process while compiling, in MB**

| | hello | primes | words | trees | large |
|---|---|---|---|---|---|
| Mote | 5.0 | 5.0 | 5.3 | 5.0 | 25 |
| C | 26 | 29 | 30 | 33 | 201 |
| C, small | 25 | 28 | 29 | 27 | 106 |
| Rust | 86 | 102 | 124 | 96 | 182 |
| Rust, small | 177 | 182 | 182 | 181 | 187 |
| Go | 62 | 63 | 64 | 61 | 91 |
| Go, small | 54 | 54 | 55 | 54 | 90 |

**Time to run, in milliseconds**

| | hello | primes | words | trees | large |
|---|---|---|---|---|---|
| Mote | 0.4 | 319 | 381 | 609 | 0.5 |
| C | 0.8 | 141 | 136 | 170 | 1.0 |
| C, small | 0.3 | 145 | 142 | 310 | 0.4 |
| Rust | 1.1 | 135 | 76 | 359 | 1.1 |
| Rust, small | 0.4 | 148 | 84 | 687 | 0.5 |
| Go | 1.7 | 161 | 153 | 237 | 2.3 |
| Go, small | 1.6 | 167 | 147 | 208 | 2.0 |
