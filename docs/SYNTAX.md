# Mote: syntax

Written 2026-12-30, updated 2026-12-31. The compiler accepts everything described here, but any of it
can still change. It covers the first version of the language. `DESIGN.md` gives the reasons, and `ROADMAP.md` lists what is not
decided.

AI agents should start with `FOR_AGENTS.md`, which is much shorter.

- **Sections 1 and 2** give a quick view, including the whole language on one page.
- **Sections 3 to 14** are the rules.
- **Sections 15 to 17** are for looking things up: built-in functions, habits and the grammar.
- **Sections 18 to 21** are about larger programs: several files, the library, functions for any type, and functions that
  are given to functions.

## 1. Four simple ideas

1. **One way to write each thing.** If two forms would mean the same, only one exists.
2. **A program is functions and data.** There are no classes or methods. A dot only reads a field.
3. **Whoever holds a value owns it.** Passing it on gives it away, and `ref` lends it instead.
4. **Nothing happens silently.** Failures, changes and risky conversions can all be seen in the code.

## 2. A complete program

```java
struct Item {
    String name;
    long cents;
    int count;
}

long total(ref List<Item> items) {
    mut long sum = 0;
    for (ref Item item : items) {
        sum += item.cents * item.count;
    }
    return sum;
}

void main() {
    mut List<Item> items = [];
    add(mut ref items, Item { name: "pen", cents: 250, count: 2 });
    add(mut ref items, Item { name: "book", cents: 1200, count: 1 });
    print("Total in cents:");
    print(total(ref items));
}
```

This prints `1700` as the total. A program starts at `main`. Functions, structs and enums can be
declared in any order.

### The language on one page

```java
// Variables (section 5)
int count = 3;                                  // cannot change
mut long sum = 0;                               // can change
mut List<int> numbers = [1, 2, 3];
mut Map<String, int> prices = Map {};

// Types of your own (sections 10 and 11)
struct Point { int x; int y; }
enum Shape { Dot, Circle(double radius) }
Point p = Point { x: 1, y: 2 };
Shape s = Shape.Circle(2.5);

// Functions: take, borrow to read, borrow to change (sections 7 and 8)
void store(List<int> a) { ... }                 // called as store(numbers)
long total(ref List<int> a) { ... }             // called as total(ref numbers)
void fill(mut ref List<int> a) { ... }          // called as fill(mut ref numbers)

// Decisions and loops (section 9)
if (count > 0) { ... } else { ... }
while (count < sum) { ... }
for (int i = 0; i < 10; i++) { ... }            // count
for (ref Point q : points) { ... }              // go through a list

// Every case of an enum must be listed (section 11)
switch (ref s) {
    case Dot -> { ... }
    case Circle(radius) -> { ... }
}

// Nothing and failure (section 12)
Option<int> found = Some(5);                    // or None
Result<int> parsed = parseInt("5");             // Ok(5), or Fail with a message
int a = parseInt("5")?;                         // take the value, or return the failure
int b = orElse(found, 0);                       // take the value, or use 0

// Lists and maps (section 13)
add(mut ref numbers, 4);
put(mut ref prices, "pen", 250);
switch (mut ref prices["pen"]) {
    case Some(price) -> { price += 10; }        // changes the map
    case None -> { ... }
}

// Contracts (section 14)
int half(int n)
    requires n >= 0
    ensures result <= n
{ ... }
```

## 3. Basics

- Every statement ends with `;`. Blocks always have braces, even for one line.
- Comments start with `//`. There are no block comments.
- Text is written in double quotes, on one line. Inside it, `\n` is a new line, `\t` a tab, `\r` a
  carriage return, `\"` a quote and `\\` a backslash. There are no others.
- Numbers are written in full: `1_000_000` or `2.5`. There are no exponents, suffixes or extra zeros at the
  start. `0xFF` is a number in hexadecimal digits, and `0b1010` in bits. Both are whole numbers like any other.
- There is no `,` after the last item of a list, a call or a struct. Only an `enum` allows one.
- Names use letters, digits and `_`, and do not start with a digit. Types you declare start with a
  capital letter, while functions and variables start with a small one. The compiler enforces this.
- A variable cannot be declared again while an earlier one with the same name is still in use. It may
  share its name with a function, because a call always has `(` after the name:
  `long total = total(ref items);`.

### Keywords

These 26 words belong to the language and cannot be used as names:

| Group | Keywords |
|---|---|
| Declaring | `struct` `enum` `void` `import` `public` |
| Types | `int` `long` `double` `byte` `boolean` |
| Changing and lending | `mut` `ref` |
| Decisions | `if` `else` `switch` `case` `default` |
| Loops | `for` `while` `break` `continue` |
| Leaving a function | `return` |
| Values | `true` `false` |
| Contracts | `requires` `ensures` |

**Built-in names** are not keywords, but programs cannot declare their own version of them:

- types: `String` `List` `Map` `Option` `Result`
- cases: `Some` `None` `Ok` `Fail`

The functions in section 15 are different: a program may declare its own `add` or `find`, which then
replaces the built-in one throughout that file. New built-in functions can therefore be added
later without breaking programs that already use the name.

Two names have a special meaning in one place: `main` is where a program starts, and `result` is the
returned value inside `ensures`.

**Reserved words** do nothing, but cannot be used as names either:

- so that the compiler can explain the Mote form: `class` `interface` `new` `this` `null` `static`
  `private` `var` `let` `const` `function` `fn` `try` `catch` `throw`
- for later features: `module` `spawn` `unsafe`

## 4. Types

| Type | Meaning | Example |
|---|---|---|
| `int` | 32-bit whole number | `42` |
| `long` | 64-bit whole number | `1_000_000` |
| `double` | 64-bit floating point | `2.5` |
| `byte` | 0 to 255 | `65` |
| `boolean` | true or false | `true` |
| `String` | text | `"hello\n"` |
| `List<T>` | any number of values of one type | `[1, 2, 3]` |
| `Map<K, V>` | values found by a key | `Map {}` |
| `Option<T>` | a value or nothing | `Some(5)`, `None` |
| `Result<T>` | a value or a failure message | `Ok(5)`, `Fail("not a number")` |
| your own | a struct or an enum | `Item`, `Payment` |

`void` means that a function returns nothing. There is no `null`.

There are no separate arrays: `List` does both jobs. Programs can use `List`, `Map`, `Option` and
`Result` with other types, but cannot declare types of that kind themselves. Functions can work with any type: see
section 20.

## 5. Variables

```java
int count = 3;              // cannot change
mut long sum = 0;           // can change
sum += count;
List<int> numbers = [];     // an empty list takes its type from the declaration
```

The type is always written, and a variable always has a starting value. Assignment is a statement,
so `if (a = b)` is an error. Write `+= 1` to add one: `++` and `--` exist only in
the header of a counting loop (section 9).

## 6. Numbers and operators

| Operators | Work on |
|---|---|
| `+` `-` `*` `/` `%` | numbers. `+` also joins two `String` values |
| `==` `!=` | numbers, booleans and `String`, compared by content, and enums in which no case carries data |
| `<` `<=` `>` `>=` | numbers and `String`. Text is ordered by code point, so `"Z" < "a"` |
| `&&` `\|\|` `!` | booleans. The right side runs only if needed |
| `&` `\|` `^` `~` | the bits of whole numbers: and, or, either but not both, and every bit turned around |
| `<<` `>>` | whole numbers: move the bits to the left or to the right |

- Evaluation is always from left to right.
- Operators only look at their values. They never take ownership.
- A whole number fits whichever number type is expected, if it is in range: `long x = 5;`.
- A minus sign that is not a subtraction counts as part of the number after it, so `-2147483648` is a
  valid `int`.
- `byte` becomes `int`, `long` or `double` automatically, and `int` becomes `long` or `double`,
  because nothing can be lost. Every other conversion is a call: `toInt(x)`, `toLong(x)`,
  `toDouble(x)`, `toByte(x)`.
- `toInt` and similar drop a fraction, and stop the program if the result does not fit.
- **Arithmetic on two `int` values gives an `int`**, even in `long x = a * b;`. If that can overflow,
  convert first: `toLong(a) * b`. Arithmetic on `byte` values gives an `int` too.
- Overflow and whole-number division by zero stop the program. Arithmetic on `double` never does: it
  can give `Infinity` or `NaN`.
- `text += x` adds to the end of a `String` without copying what is already there, so building long
  text in a loop is not slow.

**Bits.** All operators for bits also exist as `&=`, `|=`, `^=`, `<<=` and `>>=`.

```java
void main() {
    int flags = 0b0101;
    print(toString(flags & 0xF | 1 << 3));      // prints 13
    if (flags & 1 == 1) { print("the first bit is set"); }
}
```

- From tight to loose: `*` `/` `%`, then `+` `-`, `<<` `>>`, `&`, `^`, `|`, comparisons, `&&`, `||`. So `flags & 1 == 1`
  compares `flags & 1`. In C and Java it means something else.
- `<<` never overflows: bits that do not fit are lost. In `<<=` on a `byte`, only 8 bits stay.
- `>>` keeps the sign, so `-16 >> 2` is `-4`. There is no `>>>`. For an `int` without its sign, write
  `(x & 0xFFFFFFFF) >> n`, which gives a `long`.
- The type of a shift is that of its left side, and the number of places is an `int`. An `int` can be shifted by 0 to 31
  places and a `long` by 0 to 63. Anything else is an error, or stops the program with `bad-shift`.
- `0xFFFFFFFF` is 4294967295, which fits a `long` and not an `int`.

## 7. Functions

```java
int square(int x) {
    return x * x;
}
```

- Every path must return a value, unless the function is `void`. A path that ends with `stop(...)`, or
  with a `while (true)` that has no `break`, needs no `return`.
- Parameters cannot change unless marked `mut`.
- Two functions in one file cannot share a name.
- `main` is either `void main()` or `Result<void> main()`. The second can use `?` and ends with
  `return Ok();`. If it returns `Fail`, the message goes to the error output and the program exits
  with code 1. A program stopped by a mistake, such as a bad index, exits with code 2.

## 8. Owning and lending

Numbers and booleans are copied. **Everything else has one owner**, and passing it on moves it.

**The first letter tells you which.** Types that start with a small letter, such as `int`, are copied.
Types that start with a capital, such as `List`, `String` and your own, are owned, and move.

| A parameter written | Means | The call |
|---|---|---|
| `List<int> a` | takes it: the caller loses it | `f(a)` |
| `ref List<int> a` | borrows it, to read | `f(ref a)` |
| `mut ref List<int> a` | borrows it, to change | `f(mut ref a)` |

```java
long sum(ref List<int> a) {
    mut long total = 0;
    for (int x : a) {
        total += x;
    }
    return total;
}

void addZero(mut ref List<int> a) {
    add(mut ref a, 0);
}

void main() {
    mut List<int> a = [1, 2, 3];
    addZero(mut ref a);         // a is changed, and still ours
    print(sum(ref a));          // a is still ours
    List<int> b = a;            // a moves to b, so a can no longer be used
    List<int> c = copy(ref b);  // two separate lists
    print(c.length);
}                               // b and c are freed here
```

The rules:

1. A moved variable cannot be used again.
2. While something is borrowed to be changed, nothing else may use it. In a call, this starts once
   all the arguments have been worked out. Until then the others may still read it, so
   `add(mut ref a, a.length)` works. They may not change it or move it, and `f(mut ref a, ref a)` is
   an error, because both borrows would last for the whole call. So is `f(mut ref a, g(mut ref a))`:
   put the result of `g` in a variable first.
3. A borrow ends with its call, loop or `switch`. It cannot be returned or stored.
4. A field or list item cannot be moved out by naming it. Use `ref`, or `copy(ref ...)`. To take an
   item out of a list, use `removeAt` or `removeLast`.
5. Numbers and booleans are read without `ref`, since they are copied: `square(count)`. To let a
   function change one, use `mut ref`.
6. **A value that has no name yet needs no `ref`.** Text in quotes and the result of a call belong to
   nobody else, so `print("hello")` works, and writing `ref` there is an error. A variable needs it:
   `print(ref name)`.

## 9. Decisions and loops

```java
if (count > 10) {
    print("many");
} else if (count > 0) {
    print("some");
} else {
    print("none");
}

for (int i = 0; i < 10; i++) {      // 0 to 9
    print(i);
}

for (int i = items.length - 1; i >= 0; i--) {   // from the last item to the first
    print(ref items[i].name);
}

for (ref Item item : items) {   // borrow each item to read it
    print(ref item.name);
}

for (mut ref Item item : items) {   // borrow each item to change it
    item.count += 1;
}

for (Item item : items) {       // take each item: items cannot be used afterwards
    add(mut ref others, item);
}

while (sum > 100) {
    sum -= 100;
}
```

- A condition must be a `boolean`. There is no "truthy" value.
- There are two kinds of `for`: one counts, and the other goes through a list. Prefer the second when
  the position is not needed, since it cannot go past the end.
- **A counting loop works as in Java**, with three rules:
  - The counter is an `int` or a `long`, and only the header can change it. The body can read it but not
    change it, so it is written without `mut`.
  - The last part changes the counter with `i++`, `i--`, `i += 2` or `i -= 2`, by any amount.
  - All three parts are required. For a loop without an end, write `while (true)`.
- The condition is worked out again before every round, and `continue` still changes the counter.
- Without `ref`, a loop takes the list, just as a call does. Numbers and booleans are copied instead,
  so `for (int x : a)` leaves `a` as it was. Only a list you own can be taken, not a borrowed one or
  a field.
- `break` leaves a loop and `continue` goes to its next round.
- **`break` cannot be used directly inside a `switch`**, even one inside a loop. In Java and JavaScript
  it would leave the `switch`, so the same code would do something else here. To leave a loop from a
  `switch`, use `return`, or set a `boolean` that the loop checks. `continue` is allowed, because it
  means the same everywhere. What counts is whether a loop or a `switch` is nearer: a `break` in an
  `if` inside a case is an error too, while one in a loop inside a case is fine.
- A list cannot be changed in other ways while a loop goes through it. A counting loop does not borrow
  the list, so its body may change it.
- There is no `a ? b : c`.

## 10. Structs

```java
struct Point {
    int x;
    int y;
}

void main() {
    mut Point p = Point { x: 1, y: 2 };
    p.x = 5;                    // allowed, because p is mut
    print(p.x + p.y);
}
```

Every field must be given a value. A struct cannot contain itself directly, because it would never
end. It can contain itself through a `List`, a `Map` or an enum such as `Option`, which is how trees
are made.

Different fields can be borrowed at the same time:

```java
struct State {
    List<int> numbers;
    List<String> lines;
}

void writeAll(mut ref State state) {
    for (int n : state.numbers) {                       // borrows only state.numbers
        add(mut ref state.lines, toString(n));          // so state.lines is free
    }
}
```

This works when both fields are named, as here. `f(ref state)` borrows all of it. Items of a list
count as one: `ref items[i]` borrows the whole of `items`, because `i` is known only when running.

## 11. Enums and switch

An enum is one of several cases, and a case can carry data.

```java
enum Payment {
    Cash,
    Card(String number),
    Transfer(String bank, long cents),
}

String describe(ref Payment p) {
    switch (ref p) {
        case Cash -> { return "cash"; }
        case Card(number) -> { return "card " + number; }
        case Transfer(bank, cents) -> { return "transfer from " + bank; }
    }
}

void main() {
    Payment p = Payment.Card("1234");
    print(describe(ref p));
}
```

- **An enum `switch` must list every case.** It has no `default`, so that adding a case later shows
  every place that needs attention.
- A `switch` on a whole number or `String` must end with `default -> { ... }`. A `double` cannot be used,
  because rounding makes equal-looking values differ.
- `switch (ref p)` lends the data to the case, to read. `switch (mut ref p)` lends it to be changed,
  so `case Transfer(bank, cents) -> { cents += 5; }` changes `p`. `switch (p)` gives it away.
- A case may carry its own enum, as in `Add(Expr left, Expr right)`.
- Only one case runs. There is no falling through to the next one, and no `break`.
- `switch` is a statement, not a value.
- If no case of an enum carries data, its values can be compared: `if (color == Color.Red)`.

## 12. Nothing and failure

`Option` and `Result` are enums that are built in.

```java
Option<int> indexOf(ref List<int> list, int wanted) {
    for (int i = 0; i < list.length; i++) {
        if (list[i] == wanted) {
            return Some(i);
        }
    }
    return None;
}

Result<int> addText(ref String a, ref String b) {
    int x = parseInt(ref a)?;
    int y = parseInt(ref b)?;
    return Ok(x + y);
}

void main() {
    switch (addText("20", "22")) {
        case Ok(sum) -> { print(sum); }
        case Fail(message) -> { print(ref message); }
    }
}
```

- **`?` means: take the value, or return the failure to my caller.** It works only inside a function
  that itself returns a `Result`.
- A `Result` cannot be ignored. Not using one is an error.
- **Three functions take the value out of an `Option`**, so there is no need to invent a starting value
  and change it in a `switch`:

```java
int a = orElse(get(ref prices, "pen"), 0);                  // 0 if it is missing
int b = orStop(get(ref prices, "pen"), "pen has no price"); // stops: this would be a mistake
int c = orFail(get(ref prices, "pen"), "pen has no price")?; // the caller gets a failure
```

- `stop("message")` stops the program on purpose, as a bad index does. Use it for what should never
  happen, and `Fail` for what can.
- A failure is only a message. If callers must tell several kinds apart, return an enum of your own.
- Mistakes in the program, such as a bad index, are not failures. They stop it.

## 13. Lists and maps

```java
mut List<int> numbers = [10, 20, 30];
int first = numbers[0];             // numbers are copied out
numbers[1] = 25;
add(mut ref numbers, 40);
print(numbers.length);
```

Indexes are `int`, start at 0 and are always checked. If the items are not numbers or booleans, use
`ref items[i]` to lend one or `copy(ref items[i])` to copy it. Items cannot be moved by assignment, so
sorting a list of structs uses `swap(mut ref items, i, j)`, which copies nothing. `lists.sortBy` in
section 19 does that. For a list of numbers or `String`, there is `sort(mut ref list)`.

A map finds a value by its key. A `switch` can borrow what it finds:

```java
void count(mut ref Map<String, int> counts, ref String word) {
    switch (mut ref counts[word]) {
        case Some(n) -> { n += 1; }     // changes the value inside the map
        case None -> { put(mut ref counts, copy(ref word), 1); }
    }
}

void main() {
    mut Map<String, int> counts = Map {};
    count(mut ref counts, "pen");
    count(mut ref counts, "book");
    count(mut ref counts, "pen");
    for (ref String word : keys(ref counts)) {
        print(ref word);                // pen, then book
    }
    print(counts.length);               // 2
}
```

- **`counts[word]` is an `Option`**, so a missing key cannot be overlooked. It can only be written in
  `switch (ref ...)`, to read the value, or `switch (mut ref ...)`, to change it. It only looks at the
  key, as operators do. Anywhere else it is an error that names `get` and `put`.
- **In `Some`, the map is borrowed** and cannot be used in other ways. **In `None`, nothing is
  borrowed**, so the missing key can be added there.
- **`get` returns a copy**, also as an `Option`. It suits small values. Changing the copy does not
  change the map.
- **`put` takes the key and the value.** If the key exists, its value is replaced and it keeps its
  place.
- **Keys stay in the order they were added**, so a program always gives the same output.
- Keys can be `int`, `long`, `byte`, `boolean` or `String`. `double` is not allowed, because rounding
  makes equal-looking keys differ.

## 14. Contracts

A contract is checked while the program runs, and stops it when it does not hold.

```java
int divideUp(int a, int b)
    requires a >= 0 && b > 0
    ensures toLong(result) * b >= a
    ensures (result - 1) * b < a
{
    if (a % b == 0) {
        return a / b;
    }
    return a / b + 1;
}
```

`result` is the value being returned. A contract may only call functions that change nothing.
Arithmetic in a contract is checked too: without `toLong`, large values would overflow in the
contract and stop a program that is correct.

When a `requires` does not hold, the message names the line of the call, since the mistake is there, and then the line of
the requirement. For an `ensures`, it names the line of the promise.

For an `Option`, a `Result` or another enum, `case` says what must hold when that case is returned:

```java
Option<int> indexOf(ref List<int> list, int wanted)
    ensures case Some(i) -> list[i] == wanted
    ensures case None -> !contains(ref list, wanted)
```

If another case is returned, that line is not checked. Here `contains` is an ordinary function in the
program. Creating a struct with `{ }` inside a contract needs parentheses around it, so that it is not
mistaken for the start of the function's body.

## 15. Built-in functions

| Function | Does |
|---|---|
| `print(x)` | prints a number, boolean or `String` and a new line |
| `writeBytes(ref bytes)` | writes a `List<byte>` as it is, without a new line |
| `readInput()` | returns all input as `Result<String>`, which fails if it is not valid UTF-8 |
| `readBytes()` | returns all input as `Result<List<byte>>` |
| `add(mut ref list, x)` | adds to the end |
| `insert(mut ref list, i, x)` | puts `x` at position `i` and moves the later items up |
| `removeLast(mut ref list)` | takes out the last item and returns it as `Option<T>` |
| `removeAt(mut ref list, i)` | takes out the item at `i` and returns it. The later items move down |
| `swap(mut ref list, i, j)` | exchanges two items without copying them |
| `sort(mut ref list)` | puts numbers or `String` items in order, from small to large |
| `put(mut ref map, key, value)` | stores a value under a key |
| `get(ref map, key)` | returns `Option<V>` with a copy of the value |
| `has(ref map, key)` | says whether the key exists |
| `remove(mut ref map, key)` | takes the key out and returns its value as `Option<V>` |
| `keys(ref map)` | returns a new `List<K>` of the keys, in order |
| `countBytes(ref text)` | the size of a `String` in bytes |
| `countChars(ref text)` | the number of Unicode characters (code points) |
| `split(ref text, ref separator)` | returns the parts as `List<String>` |
| `join(ref parts, ref separator)` | joins a `List<String>` into one `String` |
| `find(ref text, ref part)` | returns `Option<int>` with the position where `part` first starts |
| `slice(ref text, start, end)` | returns the text from `start` up to, but not including, `end` |
| `chars(ref text)` | returns the characters as `List<String>`, one in each |
| `toBytes(ref text)` | returns the UTF-8 bytes as `List<byte>` |
| `fromBytes(ref bytes)` | returns `Result<String>`, which fails if the bytes are not valid UTF-8 |
| `trim(ref text)` | returns the text without spaces, tabs and line ends at either end |
| `copy(ref x)` | makes a separate copy of anything |
| `orElse(option, value)` | returns the value inside, or `value` if there is none. `value` is always worked out |
| `orStop(option, ref message)` | returns the value inside, or stops the program |
| `orFail(option, ref message)` | returns `Ok` with the value inside, or `Fail(message)` |
| `stop(ref message)` | stops the program with a message and the line number |
| `toInt` `toLong` `toDouble` `toByte` | convert numbers |
| `toString(x)` | turns a number or boolean into text |
| `parseInt` `parseLong` `parseDouble` | turn text into a `Result` |

`sort` compares text as `<` does, by the numbers of its characters, so `"Zoo"` comes before `"apple"`.

`get`, `has` and `remove` only look at the key, so a `String` variable is passed as `ref name`. `orElse`,
`orStop` and `orFail` take the `Option`, so a variable holding one cannot be used afterwards.

`print` and `toString` write a `double` as the shortest text that reads back as exactly the same number,
and always with a decimal point: `0.1`, `2.0`. The result is the same on every computer.

A `String` has no `length`: use `countBytes` or `countChars`. Text positions start at 0 and count
characters, as `countChars` does. A `slice` outside the text and a
`split` with an empty separator are mistakes in the program, so they stop it. `split` keeps empty
parts: splitting `"a,,b"` at `","` gives three.

Finding a position in a `String` means counting from its start, so calling `slice` for each character
is slow on long text. Go through `chars` or `toBytes` instead: finding an item in a list is immediate.

A bad position in `insert`, `removeAt` or `swap` stops the program. `insert` also accepts the length of
the list, which adds at the end.

```java
Result<int> readAmount(ref String line) {
    List<String> parts = split(ref line, ",");
    if (parts.length != 2) {
        return Fail("expected a name and an amount");
    }
    int amount = parseInt(trim(ref parts[1]))?;
    return Ok(amount);
}
```

These may accept several types, as `print` does. Functions in a program can work with any type too: see section 20.

## 16. If you know another language

An AI will often write these out of habit. The compiler should recognise each one and name the Mote
form in its error.

| Habit | In Mote |
|---|---|
| `items.add(x)` | `add(mut ref items, x)` |
| `new Item(...)` | `Item { name: "pen", ... }` |
| `new int[10]`, `int[] a` | `List<int> a = [];` |
| `var x = 5`, `let x = 5`, `const x = 5` | `int x = 5;` |
| `i++;` as a statement | `i += 1;` |
| `for (let i = 0; i < n; i++)`, `for (mut int i = 0; ...)` | `for (int i = 0; i < n; i++)` |
| `for (int i : 0..n)`, `for i in 0..n` | `for (int i = 0; i < n; i++)` |
| `a ? b : c` | `if` and `else` |
| `new Map()`, `new HashMap<>()` | `Map {}` |
| `map.get(k)`, `map.set(k, v)`, `map.put(k, v)` | `get(ref map, k)`, `put(mut ref map, k, v)` |
| `text.length` | `countBytes(ref text)` or `countChars(ref text)` |
| `text.startsWith(x)`, `text.includes(x)`, `text.toUpperCase()` | `import std/strings;`, and then `strings.startsWith(ref text, ref x)`, `strings.contains`, `strings.upper` |
| `list.reverse()`, `list.indexOf(x)`, `list.includes(x)` | `import std/lists;`, and then `lists.reverse(mut ref list)`, `lists.indexOf(ref list, ref x)`, `lists.contains` |
| `<T> void f(...)`, `f<int>(x)`, `<T extends Comparable>` | `void f<T>(...)`, `f(x)`, `<key T>`: see section 20 |
| `list.sort((a, b) => a.cents - b.cents)`, `Comparator` | `lists.sortBy(mut ref list, cheaper)`, where `cheaper` is a function: see section 21 |
| `list.map(...)`, `list.filter(...)` | a loop |
| `map[k] = v` | `put(mut ref map, k, v)` |
| `null`, `undefined` | `None` |
| `x.unwrap()`, `x!` | `orStop(x, "why it must exist")` |
| `x ?? y`, `x.orElse(y)` | `orElse(x, y)` |
| `panic(...)`, `assert(...)` | `stop(...)`, inside an `if` where needed |
| `try`, `catch`, `throw` | `Result`, `Fail` and `?` |
| `(int) x`, `x as int` | `toInt(x)` |
| `"n = " + 5` | `"n = " + toString(5)` |
| `x >>> n` | `(x & 0xFFFFFFFF) >> n`, which is a `long` |
| `===` | `==` |
| `break;` at the end of a `case` | nothing: only one case runs |
| `class`, `static`, `private`, `this` | plain functions and structs. Only `public` exists: see section 18 |
| `import { total } from "./prices"`, `import java.util.List;` | `import shop/prices;`, and then `prices.total(...)` |
| `&x`, `&mut x` | `ref x`, `mut ref x` |
| `fn`, `function` | `int name(...) { ... }` |

## 17. Grammar

`{ x }` means any number of times, `[ x ]` means optional, and quoted text is literal.

```
program     = { "import" name { "/" name } ";" } { [ "public" ] ( struct | enum | function ) } ;
struct      = "struct" TypeName "{" { type name ";" } "}" ;
enum        = "enum" TypeName "{" case { "," case } [ "," ] "}" ;
case        = TypeName [ "(" type name { "," type name } ")" ] ;
function    = ( type | "void" ) name [ types ] "(" [ given { "," given } ] ")" { contract } block ;
types       = "<" [ "key" ] TypeName { "," [ "key" ] TypeName } ">" ;
given       = param | ( type | "void" ) name "(" [ param { "," param } ] ")" ;
param       = [ "mut" ] [ "ref" ] type name ;
contract    = "requires" expr | "ensures" [ "case" pattern "->" ] expr ;

type        = "int" | "long" | "double" | "byte" | "boolean" | "String" | [ module ] TypeName
            | ( "List" | "Option" ) "<" type ">"
            | "Map" "<" type "," type ">"
            | "Result" "<" ( type | "void" ) ">" ;

block       = "{" { statement } "}" ;
statement   = [ "mut" ] type name "=" expr ";"
            | place ( "=" | "+=" | "-=" | "*=" | "/=" | "%="
                    | "&=" | "|=" | "^=" | "<<=" | ">>=" ) expr ";"
            | expr ";"
            | "if" "(" expr ")" block { "else" "if" "(" expr ")" block } [ "else" block ]
            | "while" "(" expr ")" block
            | "for" "(" [ [ "mut" ] "ref" ] type name ":" expr ")" block
            | "for" "(" ( "int" | "long" ) name "=" expr ";" expr ";" step ")" block
            | "switch" "(" argument ")" "{" { arm } "}"
            | "return" [ expr ] ";" | "break" ";" | "continue" ";" ;
step        = name ( "++" | "--" | ( "+=" | "-=" ) expr ) ;
arm         = ( "case" ( pattern | [ "-" ] literal ) | "default" ) "->" block ;
pattern     = TypeName [ "(" name { "," name } ")" ] ;
place       = name { "." name | "[" expr "]" } ;

expr        = and { "||" and } ;
and         = compare { "&&" compare } ;
compare     = bitor [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" ) bitor ] ;
bitor       = bitxor { "|" bitxor } ;
bitxor      = bitand { "^" bitand } ;
bitand      = shift { "&" shift } ;
shift       = sum { ( "<<" | ">>" ) sum } ;
sum         = product { ( "+" | "-" ) product } ;
product     = unary { ( "*" | "/" | "%" ) unary } ;
unary       = ( "-" | "!" | "~" ) unary | postfix ;
postfix     = primary { "." name | "[" expr "]" | "?" } ;
primary     = literal | name | call | make | list | "(" expr ")" ;
call        = [ module ] name "(" [ argument { "," argument } ] ")" ;
argument    = [ [ "mut" ] "ref" ] expr | [ module ] name ;
make        = [ module ] TypeName "{" [ name ":" expr { "," name ":" expr } ] "}"
            | [ [ module ] TypeName "." ] TypeName [ "(" [ expr { "," expr } ] ")" ] ;
list        = "[" [ expr { "," expr } ] "]" ;
literal     = number | text | "true" | "false" ;
module      = name "." ;
```

In a counting loop, the `name` in `step` must be the counter.

`name` starts with a small letter and `TypeName` with a capital. This is why the parser can always
tell a type from a variable without knowing what has been declared.

## 18. Programs of several files

Each file is a module. `import` names another file by its path, without `.mt`, and its last part becomes the name of
the module. This is the file `shop/prices.mt`:

```java
public struct Item { String name; int cents; }

public long total(ref List<Item> items) {
    mut long sum = 0;
    for (ref Item item : items) { sum += rounded(item.cents); }
    return sum;
}

int rounded(int cents) { return (cents + 2) / 5 * 5; }      // only this file can use it
```

And this is the program, `main.mt`:

```java
import shop/prices;

void main() {
    List<prices.Item> items = [prices.Item { name: "pen", cents: 250 }];
    print(prices.total(ref items));
}
```

`mote run main.mt` finds the other files itself.

- **Paths start at the folder of the program that is run**, in every file. Folders and files have only small letters,
  digits and `_` in their names. A path cannot lead out of that folder.
- **What another file declares is always written with the module's name**: `prices.total(...)`, `prices.Item`,
  `prices.Color.Red`. After `case`, the name of the case is enough, as always.
- **Only what is marked `public` can be used by other files.** That is a whole function, struct or enum. All fields and
  cases of a public type can be used. A public declaration cannot mention a type that is not public.
- Imports come first in a file. Every file imports what it uses itself.
- Two files cannot import each other, directly or through others. Move what both need to a third file.
- Variables cannot have the name of a module that the file imports. Two imports in one file cannot end in the same name.
- Importing runs nothing. A `main` in an imported file is not used.
- A program can have up to 200 files besides the first, each up to 1 MB.
- Paths that start with `std/` mean the library that comes with Mote, as the next section says.

`mote outline shop/prices.mt` shows what other files can use of one: its public declarations with their contracts and
comments, without the bodies.

## 19. The library that comes with Mote

It is written in ordinary Mote, in the folder `std/`, and a program imports the parts that it uses. Nothing has to be
installed. It has three parts so far, and `mote outline std/strings` shows one of them.

```java
import std/strings;

void main() {
    for (String line : strings.lines("pen, 2\nbook, 10")) {
        List<String> parts = split(ref line, ", ");
        print(strings.padEnd(ref parts[0], 6, ".") + strings.padStart(ref parts[1], 4, "."));
    }
}
```

This prints `pen......2` and `book....10`.

### `std/strings`

All arguments that are a `String` are lent, with `ref` for a variable. Positions count characters from 0.

| Function | Does |
|---|---|
| `strings.contains(s, part)` | says whether `part` is anywhere in the text |
| `strings.startsWith(s, start)` | says whether the text starts with `start` |
| `strings.endsWith(s, end)` | says whether the text ends with `end` |
| `strings.findFrom(s, part, from)` | returns `Option<int>` with the position where `part` first starts, at `from` or later |
| `strings.findLast(s, part)` | returns `Option<int>` with the position where `part` last starts |
| `strings.count(s, part)` | how often `part` occurs. Ones that overlap count once |
| `strings.replace(s, old, by)` | replaces every `old` |
| `strings.repeat(s, times)` | the text, `times` times |
| `strings.upper(s)` | turns `a` to `z` into capitals. All other letters stay, such as `é` |
| `strings.lower(s)` | turns `A` to `Z` into small letters. All other letters stay |
| `strings.padStart(s, width, fill)` | adds `fill` before the text until it has `width` characters |
| `strings.padEnd(s, width, fill)` | the same, after the text |
| `strings.trimStart(s)` | without spaces, tabs and line ends at the start |
| `strings.trimEnd(s)` | the same, at the end |
| `strings.lines(s)` | returns the lines as `List<String>`, without `\n` or `\r\n` |
| `strings.words(s)` | returns the parts between spaces, tabs and line ends, without empty ones |

An empty `part`, `old` or `fill`, or a negative `from` or `times`, is a mistake in the program where it makes no sense.
It stops the program, and the message names the line of the call.

### `std/lists`

`reverse` and `sortBy` work with lists of any type. The others compare items, so these must be numbers other than
`double`, booleans or text. Positions count from 0.

| Function | Does |
|---|---|
| `lists.reverse(mut ref list)` | puts the items in the opposite order |
| `lists.indexOf(ref list, ref x)` | returns `Option<int>` with the position of the first item that equals `x` |
| `lists.contains(ref list, ref x)` | says whether an item equals `x` |
| `lists.unique(ref list)` | returns a new list with the first of all items that are equal, in the same order |
| `lists.sortBy(mut ref list, before)` | puts the items in order. `before(ref a, ref b)` says whether `a` comes before `b`. Equal items keep their order. This works for every type |

### `std/http`

A web server. This one counts its visitors:

```java
import std/http;

struct Counter { int visits; }

http.Response answer(mut ref Counter counter, ref http.Request request) {
    if (request.path == "/") {
        counter.visits += 1;
        return http.text(200, "visit " + toString(counter.visits) + "\n");
    }
    return http.text(404, "nothing here\n");
}

Result<void> main() {
    mut Counter counter = Counter { visits: 0 };
    return http.serve(8080, mut ref counter, answer);
}
```

**A program may be a server only if whoever starts it allows that**, and for which port. Otherwise `http.serve` returns a `Fail`:

```sh
mote run --allow listen:8080 server.mt              # for programs on this computer only
mote run --allow listen-public:8080 server.mt       # for everyone who can reach this computer
MOTE_ALLOW=listen:8080 ./server                     # the same for a program that `mote build` made
```

| Function | Does |
|---|---|
| `http.serve(port, mut ref state, answer)` | waits for requests, and calls `answer(mut ref state, ref request)` for each. Returns `Result<void>`, but only if it cannot go on |
| `http.text(status, body)` | makes a `Response` of plain text |
| `http.html(status, body)` | the same for a page |
| `http.json(status, body)` | the same for JSON, which the program writes itself |
| `http.parameter(ref request, name)` | returns `Option<String>` with a value from the query: `pen` for `item` in `?item=pen&count=2` |

- **A `Request`** has `method`, `path`, `query`, `headers` and `body`. The names of headers have small letters. `body` is a
  `List<byte>`, which `fromBytes` turns into text.
- **A `Response`** has `status`, `headers` and `body`. More headers are added with `put(mut ref response.headers, name, value)`.
- **`state`** is kept between requests, in memory only. It can be of any type.
- **Many connections, one answer at a time.** The server watches up to 1,000 connections at once, and calls `answer` when a
  request is complete. So slow visitors do not hold up the others, and two answers never change `state` at the same time.
  But a slow `answer` makes all others wait.
- **Limits on time:** 10 seconds for the headers of a request, 60 seconds for its body, and 60 seconds for the response, or more if it is large.
- **Limits on memory:** the server answers 503 by itself when the bodies that are still coming would need more than 16 MB
  together, or when more than 64 MB of responses wait to be sent.
- There is no HTTPS. On the open internet, put a server such as nginx in front, which also handles far more connections.
- A mistake in the program, such as a bad index, stops the whole server.
- A request can have up to 16 KB of headers and 1 MB of body. What is wrong or too large is answered without calling `answer`.

## 20. Functions for any type

`<T>` after the name of a function says that `T` stands for a type that each call chooses:

```java
List<T> joined<T>(ref List<T> a, ref List<T> b) {
    mut List<T> all = copy(ref a);
    for (ref T x : b) { add(mut ref all, copy(ref x)); }
    return all;
}

void main() {
    List<int> numbers = joined([1, 2], [3]);
    List<String> words = joined(["pen"], ["ink", "book"]);
    print(numbers.length + words.length);
}
```

This prints `6`. A call is written like any other, without `<` and `>`: the compiler finds the type.

- **Inside the function, nothing is known about `T`.** It may do only what works for every type: own it, move it, lend it,
  copy it with `copy(ref x)`, and store it in a list, a map or an `Option`. It cannot print, compare or add it.
- **`T` is owned, whatever it turns out to be.** Using it moves it, and reading it needs `ref`, as for every type with a
  capital letter. `for (T x : items)` takes the list, even in a call for a list of `int`.
- **`ref T` stays a borrow when `T` is a number.** So a variable needs `ref` in the call: `lists.contains(ref numbers,
  ref n)`. A number that has no name needs nothing: `lists.contains(ref numbers, 5)`.
- **`<key T>` allows only types that can be the key of a map**: `int`, `long`, `byte`, `boolean` and `String`. In return,
  the function can use `T` as a key, and compare values with `==` and `!=`. `key` has this meaning only here, so it can
  still be the name of a variable.
- **The type comes from the arguments**, from left to right. Once one has shown what `T` is, the others must fit it. If
  none shows it, the type that is expected decides, as for `[]`: `List<int> a = none();`. If that does not help either, it
  is an error: put the value in a variable first.
- A function can take several types: `<key K, V>`. Each must occur in its parameters or its result.
- Structs and enums cannot take types yet.

A function is checked once for every `T`, so a mistake in it is found even if nothing calls it.

## 21. Functions that are given to functions

A parameter can be a function. It is written like the first line of the function that it expects, and the call gives the
name of one:

```java
import std/lists;

struct Item { String name; long cents; }

boolean cheaper(ref Item a, ref Item b) { return a.cents < b.cents; }

int countIf<T>(ref List<T> items, boolean wanted(ref T item)) {
    mut int n = 0;
    for (ref T item : items) { if (wanted(ref item)) { n += 1; } }
    return n;
}

boolean isCheap(ref Item item) { return item.cents < 500; }

void main() {
    mut List<Item> items = [Item { name: "book", cents: 1200 }, Item { name: "pen", cents: 250 }];
    lists.sortBy(mut ref items, cheaper);
    print(ref items[0].name);
    print(countIf(ref items, isCheap));
}
```

This prints `pen` and `1`.

- **Only the name of a function can be given**, also of another file: `prices.cheaper`. There are no functions without a
  name, such as `x => x + 1`.
- **The types and the marks must be exactly those asked for**, after `T` is replaced. To sort a `List<int>`, the function
  is `boolean larger(ref int a, ref int b)`.
- **The function can only be called, or given on.** It cannot be stored in a variable, a field or a list, or returned.
- **It sees only its arguments.** If it needs more, such as a limit that the caller knows, write a loop instead.
- A function with a `requires`, with a `<T>`, or with functions among its own parameters cannot be given. Neither can a
  built-in one. Write a small function that calls it.
- A variable cannot have the name of a function that was given.
- A contract can call a given function, but then that one must not print or read input.
