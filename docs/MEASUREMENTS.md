# Mote: measurements

Measured 2027-01-01 with `make bench`, which repeats everything in a Linux container and prints the tables below. `tests/bench/`
has the programs. They show how near Mote is to its goals in `DESIGN.md`: small programs, little memory and fast compiling.

## 1. What they show

| Goal | Result |
|---|---|
| **Small programs** | **Reached for small ones.** 24 to 36 KB with nothing else needed. Only C is as small. The smallest Rust is about 10 times larger and the smallest Go about 40 to 60 times. But 1,000 functions take 308 KB, and only 97 KB in C: **Mote's machine code is about three times as long as it could be** |
| **Little memory** | **Mixed.** 44 KB for the smallest program, close to C. But `words` needs 2.5 times the memory of the small Rust program and 6 times that of the small C one |
| **Fast compiling** | **Reached.** About as fast as C for small programs, and faster than Rust and Go. 1,000 functions take 0.5 seconds, as in Go, and the compiler needs much less memory than all others: 28 MB there, where Go needs 93 |
| **Fast programs** | **The weakest point**, though not one of the goals. Mote is 2 to 5 times slower than the fastest in the three programs that do real work |

## 2. What should get better

1. **Shorter machine code.** One function of `large` was taken apart, and much of it is easy to avoid:
   - jumps to the very next instruction, which do nothing
   - 4 bytes for every small number and every distance, where 1 would do. `cmp rbx, 50` takes 7 bytes instead of 4
   - zero put into a register with 5 bytes instead of 2
   - a number made 64 bits wide again after each calculation, needed or not
   - copies from one register to another that could be left out

   **Faster** code is a larger task. Only five values of a function are kept in registers, and small functions
   are never copied into their callers. Which of these costs most is not measured.
2. **Memory for text.** `words` keeps all its input, then a list of its lines and a copy of every word. A `split` that lends its
   parts, or reading line by line, would avoid most of that. A server needs the second one anyway.
3. **Lists that grow.** `primes` needs 35 MB instead of 20, because a full list doubles its space. A way to
   ask for the space at once would avoid it.
4. **Compiling twice.** `bin/mote build` starts the compiler once to look for mistakes and again to make the program. One
   start could do both, and should save up to half of the time.

The causes come from reading the code, and how much each one costs was not measured.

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
| Mote | 24 | 24 | 36 | 24 | 308 |
| C | 16* | 16* | 16* | 20* | 196* |
| C, small | 17 | 33 | 58 | 33 | 97 |
| Rust | 4,499* | 4,500* | 4,541* | 4,501* | 4,499* |
| Rust, small | 365 | 373 | 389 | 373 | 373 |
| Go | 2,287 | 2,292 | 2,335 | 2,292 | 2,618 |
| Go, small | 1,476 | 1,480 | 1,508 | 1,480 | 1,708 |

**Most memory while running, in KB**

| | hello | primes | words | trees | large |
|---|---|---|---|---|---|
| Mote | 44 | 34,824 | 23,488 | 10,280 | 332 |
| C | 1,248 | 20,792 | 5,940 | 9,564 | 1,512 |
| C, small | 36 | 19,456 | 3,644 | 8,812 | 116 |
| Rust | 1,808 | 21,288 | 10,916 | 18,220 | 1,908 |
| Rust, small | 256 | 19,624 | 9,300 | 17,704 | 264 |
| Go | 1,968 | 23,412 | 8,428 | 14,716 | 2,224 |
| Go, small | 2,044 | 23,388 | 8,484 | 12,828 | 2,236 |

**Time to compile, in milliseconds**

| | hello | primes | words | trees | large |
|---|---|---|---|---|---|
| Mote | 51 | 55 | 69 | 47 | 473 |
| C | 45 | 53 | 71 | 155 | 9,460 |
| C, small | 27 | 40 | 58 | 38 | 3,763 |
| Rust | 96 | 116 | 318 | 94 | 2,641 |
| Rust, small | 2,877 | 2,827 | 2,878 | 2,451 | 4,315 |
| Go | 282 | 225 | 256 | 250 | 503 |
| Go, small | 226 | 193 | 203 | 172 | 534 |

**Most memory of one process while compiling, in MB**

| | hello | primes | words | trees | large |
|---|---|---|---|---|---|
| Mote | 5.2 | 5.6 | 5.8 | 7.4 | 28 |
| C | 26 | 29 | 31 | 34 | 201 |
| C, small | 25 | 28 | 30 | 27 | 106 |
| Rust | 80 | 99 | 123 | 95 | 194 |
| Rust, small | 176 | 182 | 186 | 184 | 196 |
| Go | 61 | 62 | 64 | 63 | 93 |
| Go, small | 53 | 54 | 56 | 54 | 94 |

**Time to run, in milliseconds**

| | hello | primes | words | trees | large |
|---|---|---|---|---|---|
| Mote | 0.7 | 322 | 368 | 595 | 0.6 |
| C | 1.3 | 126 | 121 | 152 | 0.9 |
| C, small | 0.5 | 146 | 125 | 299 | 0.4 |
| Rust | 1.4 | 140 | 67 | 362 | 1.1 |
| Rust, small | 0.7 | 154 | 75 | 679 | 0.5 |
| Go | 3.4 | 146 | 168 | 227 | 1.7 |
| Go, small | 3.2 | 156 | 175 | 204 | 1.8 |
