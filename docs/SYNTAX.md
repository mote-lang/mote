# Mote: syntax

Draft, written 2026-12-30. **There is no compiler yet**, so any of this can still change. It covers
the first version of the language. `DESIGN.md` gives the reasons behind it.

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

## 3. Basics

- Every statement ends with `;`. Blocks always have braces, even for one line.
- Comments start with `//`. There are no block comments.
- Names use letters, digits and `_`, and do not start with a digit. Types you declare start with a
  capital letter, while functions and variables start with a small one. The compiler enforces this.
- A name cannot be declared again while an earlier one with the same name is still in use.

### Keywords

These 24 words belong to the language and cannot be used as names:

| Group | Keywords |
|---|---|
| Declaring | `struct` `enum` `void` |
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
- the functions in section 15

Two names have a special meaning in one place: `main` is where a program starts, and `result` is the
returned value inside `ensures`.

**Reserved words** do nothing, but cannot be used as names either:

- so that the compiler can explain the Mote form: `class` `interface` `new` `this` `null` `static`
  `public` `private` `var` `let` `const` `function` `fn` `try` `catch` `throw`
- for later features: `import` `module` `spawn` `join` `unsafe`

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
`Result` with other types, but cannot declare types of that kind themselves.

## 5. Variables

```java
int count = 3;              // cannot change
mut long sum = 0;           // can change
sum += count;
List<int> numbers = [];     // an empty list takes its type from the declaration
```

The type is always written, and a variable always has a starting value. Assignment is a statement,
so `if (a = b)` is an error. There is no `++` or `--`: write `+= 1`.

## 6. Numbers and operators

| Operators | Work on |
|---|---|
| `+` `-` `*` `/` `%` | numbers. `+` also joins two `String` values |
| `==` `!=` | numbers, booleans and `String`, compared by content |
| `<` `<=` `>` `>=` | numbers |
| `&&` `\|\|` `!` | booleans. The right side runs only if needed |

- Evaluation is always from left to right.
- Operators only look at their values. They never take ownership.
- A whole number fits whichever number type is expected, if it is in range: `long x = 5;`.
- `int` becomes `long` or `double` automatically, because nothing can be lost. Every other
  conversion is a call: `toInt(x)`, `toLong(x)`, `toDouble(x)`, `toByte(x)`.
- `toInt` and similar drop a fraction, and stop the program if the result does not fit.
- Overflow and whole-number division by zero stop the program.

## 7. Functions

```java
int square(int x) {
    return x * x;
}
```

- Every path must return a value, unless the function is `void`.
- Parameters cannot change unless marked `mut`.
- Two functions cannot share a name.

## 8. Owning and lending

Numbers and booleans are copied. **Everything else has one owner**, and passing it on moves it.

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
2. While something is borrowed to be changed, nothing else may use it.
3. A borrow ends with its call, loop or `switch`. It cannot be returned or stored.
4. A field or list item cannot be moved out. Use `ref`, or `copy(ref ...)`.
5. Numbers and booleans are read without `ref`, since they are copied: `square(count)`. To let a
   function change one, use `mut ref`.
6. **A value that has no name yet needs no `ref`.** Text in quotes and the result of a call belong to
   nobody else, so `print("hello")` works. A variable needs it: `print(ref name)`.

## 9. Decisions and loops

```java
if (count > 10) {
    print("many");
} else if (count > 0) {
    print("some");
} else {
    print("none");
}

for (int i : 0..10) {           // 0 to 9
    print(i);
}

for (ref Item item : items) {   // borrow each item to read it
    print(ref item.name);
}

for (mut ref Item item : items) {   // borrow each item to change it
    item.count += 1;
}

while (sum > 100) {
    sum -= 100;
}
```

- A condition must be a `boolean`. There is no "truthy" value.
- `break` leaves a loop and `continue` goes to its next round.
- A list cannot be changed in other ways while a loop goes through it.
- There is no Java-style `for (int i = 0; ...)`, and no `a ? b : c`.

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

Every field must be given a value. A struct cannot contain itself directly, but it can contain a
`List` of itself, which is how trees are made.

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
- A `switch` on a number or `String` must end with `default -> { ... }`.
- `switch (ref p)` lends the data to the case. `switch (p)` gives it away.
- Only one case runs. There is no falling through to the next one.
- `switch` is a statement, not a value.

## 12. Nothing and failure

`Option` and `Result` are enums that are built in.

```java
Option<int> indexOf(ref List<int> list, int wanted) {
    for (int i : 0..list.length) {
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
`ref items[i]` to lend one or `copy(ref items[i])` to copy it.

A map finds a value by its key:

```java
void count(mut ref Map<String, int> counts, ref String word) {
    switch (get(ref counts, ref word)) {
        case Some(n) -> { put(mut ref counts, copy(ref word), n + 1); }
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

- **`get` returns an `Option`**, so a missing key cannot be overlooked.
- **`get` returns a copy.** Changing the copy does not change the map: use `put` to store it again.
  This is simple, but slow for large values.
- **`put` takes the key and the value.** If the key exists, its value is replaced and it keeps its
  place.
- **Keys stay in the order they were added**, so a program always gives the same output.
- Keys can be `int`, `long`, `byte`, `boolean` or `String`. `double` is not allowed, because rounding
  makes equal-looking keys differ.

## 14. Contracts

These arrive in step 3, but the words `requires` and `ensures` are reserved from the start.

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

## 15. Built-in functions

| Function | Does |
|---|---|
| `print(x)` | prints a number, boolean or `String` and a new line |
| `readInput()` | returns all input as `Result<String>` |
| `add(mut ref list, x)` | adds to the end |
| `removeLast(mut ref list)` | returns `Option<T>` with the last item |
| `put(mut ref map, key, value)` | stores a value under a key |
| `get(ref map, key)` | returns `Option<V>` with a copy of the value |
| `has(ref map, key)` | says whether the key exists |
| `remove(mut ref map, key)` | takes the key out and returns its value as `Option<V>` |
| `keys(ref map)` | returns a new `List<K>` of the keys, in order |
| `countBytes(ref text)` | the size of a `String` in bytes |
| `countChars(ref text)` | the number of Unicode characters (code points) |
| `split(ref text, ref separator)` | returns the parts as `List<String>` |
| `find(ref text, ref part)` | returns `Option<int>` with the position where `part` first starts |
| `slice(ref text, start, end)` | returns the text from `start` up to, but not including, `end` |
| `trim(ref text)` | returns the text without spaces, tabs and line ends at either end |
| `copy(ref x)` | makes a separate copy of anything |
| `toInt` `toLong` `toDouble` `toByte` | convert numbers |
| `toString(x)` | turns a number or boolean into text |
| `parseInt` `parseLong` `parseDouble` | turn text into a `Result` |

`get`, `has` and `remove` only look at the key, so a `String` variable is passed as `ref name`.

Text positions start at 0 and count characters, as `countChars` does. A `slice` outside the text and a
`split` with an empty separator are mistakes in the program, so they stop it. `split` keeps empty
parts: splitting `"a,,b"` at `","` gives three.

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

These may accept several types, as `print` does. Functions in a program cannot.

## 16. If you know another language

An AI will often write these out of habit. The compiler should recognise each one and name the Mote
form in its error.

| Habit | In Mote |
|---|---|
| `items.add(x)` | `add(mut ref items, x)` |
| `new Item(...)` | `Item { name: "pen", ... }` |
| `new int[10]`, `int[] a` | `List<int> a = [];` |
| `var x = 5`, `let x = 5`, `const x = 5` | `int x = 5;` |
| `i++` | `i += 1;` |
| `for (int i = 0; i < n; i++)` | `for (int i : 0..n)` |
| `a ? b : c` | `if` and `else` |
| `new Map()`, `new HashMap<>()` | `Map {}` |
| `map.get(k)`, `map.set(k, v)`, `map.put(k, v)` | `get(ref map, k)`, `put(mut ref map, k, v)` |
| `text.length` | `countBytes(ref text)` or `countChars(ref text)` |
| `null`, `undefined` | `None` |
| `try`, `catch`, `throw` | `Result`, `Fail` and `?` |
| `(int) x`, `x as int` | `toInt(x)` |
| `"n = " + 5` | `"n = " + toString(5)` |
| `===` | `==` |
| `class`, `static`, `public`, `this` | plain functions and structs |
| `&x`, `&mut x` | `ref x`, `mut ref x` |
| `fn`, `function` | `int name(...) { ... }` |

## 17. Grammar

`{ x }` means any number of times, `[ x ]` means optional, and quoted text is literal.

```
program     = { struct | enum | function } ;
struct      = "struct" TypeName "{" { type name ";" } "}" ;
enum        = "enum" TypeName "{" case { "," case } [ "," ] "}" ;
case        = TypeName [ "(" type name { "," type name } ")" ] ;
function    = ( type | "void" ) name "(" [ param { "," param } ] ")" { contract } block ;
param       = [ "mut" ] [ "ref" ] type name ;
contract    = ( "requires" | "ensures" ) expr ;

type        = "int" | "long" | "double" | "byte" | "boolean" | "String" | TypeName
            | ( "List" | "Option" ) "<" type ">"
            | "Map" "<" type "," type ">"
            | "Result" "<" ( type | "void" ) ">" ;

block       = "{" { statement } "}" ;
statement   = [ "mut" ] type name "=" expr ";"
            | place ( "=" | "+=" | "-=" | "*=" | "/=" | "%=" ) expr ";"
            | expr ";"
            | "if" "(" expr ")" block { "else" "if" "(" expr ")" block } [ "else" block ]
            | "while" "(" expr ")" block
            | "for" "(" [ [ "mut" ] "ref" ] type name ":" expr [ ".." expr ] ")" block
            | "switch" "(" argument ")" "{" { arm } "}"
            | "return" [ expr ] ";" | "break" ";" | "continue" ";" ;
arm         = ( "case" ( pattern | literal ) | "default" ) "->" block ;
pattern     = TypeName [ "(" name { "," name } ")" ] ;
place       = name { "." name | "[" expr "]" } ;

expr        = and { "||" and } ;
and         = compare { "&&" compare } ;
compare     = sum [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" ) sum ] ;
sum         = product { ( "+" | "-" ) product } ;
product     = unary { ( "*" | "/" | "%" ) unary } ;
unary       = ( "-" | "!" ) unary | postfix ;
postfix     = primary { "." name | "[" expr "]" | "?" } ;
primary     = literal | name | call | make | list | "(" expr ")" ;
call        = name "(" [ argument { "," argument } ] ")" ;
argument    = [ [ "mut" ] "ref" ] expr ;
make        = TypeName "{" [ name ":" expr { "," name ":" expr } ] "}"
            | [ TypeName "." ] TypeName [ "(" [ expr { "," expr } ] ")" ] ;
list        = "[" [ expr { "," expr } ] "]" ;
literal     = number | text | "true" | "false" ;
```

`name` starts with a small letter and `TypeName` with a capital. This is why the parser can always
tell a type from a variable without knowing what has been declared.

## 18. Not decided yet

- **Text.** `String` has no `length`, because languages disagree on what it counts. The two counting
  functions say it plainly. What people see as one character, such as some emoji, can be several to
  `countChars`. Changing between capital and small letters, and replacing text, are not covered.
- **Changing a large value in a map** without copying it. `remove`, change and `put` avoids the copy,
  but moves the key to the end.
- **Changing a value in a contract.** `ensures` needs a way to mention the value from before.
- **Later features:** modules, permissions, tasks and bitwise operators have no syntax yet.
