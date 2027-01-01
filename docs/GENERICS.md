# Mote: functions and types for any type

Written 2026-12-31 and decided the same day. This is item 4 of step 5 in `ROADMAP.md`. Section 5 says what works so
far, and sections 20 and 21 of `SYNTAX.md` have the rules of that. The examples of the rest are marked as plain text, because the
compiler rejects them today.

## 1. The problem

Built-in functions such as `add` and `copy` work with any list. Before this, a function in a program could not. So:

- `sort` puts only numbers and text in order. Every program that sorts a list of structs writes its own loop.
- A library could not offer `reverse`, `indexOf` or `unique` for lists, only one version for each type.
- There is no `Set<T>`, and nobody can write one.

Code that an agent writes again each time can be wrong each time. That is the case for this feature. The case against is
that it is the largest addition to the language so far.

## 2. What it looks like

**A function for any type.** `<T>` after the name says that `T` stands for a type that the caller chooses:

```
void reverse<T>(mut ref List<T> items) {
    for (int i = 0; i < items.length / 2; i++) {
        swap(mut ref items, i, items.length - 1 - i);
    }
}
```

The call is an ordinary call: `reverse(mut ref prices)`. The compiler finds `T` itself, and a call never has `<` and `>`.

**A function given to a function.** The parameter is written like the first line of the function that it expects:

```
void sortBy<T>(mut ref List<T> items, boolean before(ref T a, ref T b)) {
    for (int i = 1; i < items.length; i++) {
        mut int k = i;
        while (k > 0 && before(ref items[k], ref items[k - 1])) {
            swap(mut ref items, k, k - 1);
            k -= 1;
        }
    }
}

boolean cheaper(ref Item a, ref Item b) { return a.cents < b.cents; }

void main() {
    ...
    sortBy(mut ref items, cheaper);
}
```

A real library would use a faster way to sort. The declaration and the call would be the same.

**A type for any type.** This is a file `std/sets.mt`:

```
public struct Set<key T> { Map<T, boolean> items; }

public Set<T> empty<key T>() { return Set { items: Map {} }; }
public void add<key T>(mut ref Set<T> set, T item) { put(mut ref set.items, item, true); }
public boolean contains<key T>(ref Set<T> set, ref T item) { return has(ref set.items, ref item); }
```

And a program that uses it:

```
mut sets.Set<String> seen = sets.empty();
sets.add(mut ref seen, "pen");
print(sets.contains(ref seen, "pen"));
```

Enums work the same way: `enum Tree<T> { Leaf, Node(Tree<T> left, T value, Tree<T> right) }`.

## 3. The rules

### What a function may do with a `T`

It knows nothing about `T`, so it may do only what works for every type: **own it, move it, lend it, copy it with
`copy(ref x)`, and store it** in a list, a struct or an enum. Inside the function, `T` follows the rules for types with a
capital letter, as its name says: using it moves it.

It may not compare, print, add or convert it. For anything that depends on the type, the caller passes a function.

### `key`: the one exception

`<key T>` allows only types that can be the key of a map: `int`, `long`, `byte`, `boolean` and `String`. In return, the
function may use `T` as a key and compare two values with `==` and `!=`.

`key` is the only mark of this kind, and programs cannot make others. It has this meaning only between `<` and `>`, so
variables can still be called `key`.

### How the compiler finds `T`

1. From the arguments, from left to right.
2. If they do not say, from the type that is expected, as for `[]` and `Map {}` today. This is how
   `sets.Set<String> seen = sets.empty();` works.
3. If that does not say either, it is an error. The fix is to put the value in a variable first, because its type is
   always written.

Once `T` is known, the later arguments must fit it by the ordinary rules. The first one that mentions `T` decides, so an
`int` before a `long` is an error.

### Functions as arguments

- Only the **name of a declared function** can be passed. There are no functions without a name, as in `x => x + 1`.
- Such a parameter can be called, and passed on to another function. It cannot be stored in a variable, a field or a list.
- The types and the marks must be exactly those asked for, after `T` is replaced. To sort a `List<int>`, the function is
  `boolean larger(ref int a, ref int b)`.
- A function with a `requires` cannot be passed, because the one that calls it cannot know the requirement.
- Built-in functions, and functions that have a `<T>` themselves, cannot be passed at first.
- If the passed function prints or reads input, the function that passes it counts as doing so. Contracts therefore stay
  free of side effects, and permissions can later follow the same path.

**What this cannot do:** a passed function sees only its arguments. `filter(ref items, x => x.cents > limit)` has no
Mote form, because `limit` belongs to the caller. Programs use a loop, which is as short. This is the price of a simple
rule: a passed function can never hold on to borrowed data.

## 4. Why this way

| Choice | Why | Other ways |
|---|---|---|
| A function is checked **once, for every `T`** | A mistake is found when the library is written, and the error is in the library. `mote outline` shows everything that a caller must know | Check again for each type, as C++ does: more freedom, but the errors appear deep inside code that the agent did not write |
| One fixed mark, `key` | It is enough for sets and for searching | Traits or interfaces: `DESIGN.md` leaves them out, because what a call runs must be known from its name |
| An order is always passed as a function | `sortBy(mut ref items, cheaper)` says at the call how it sorts | A second mark for types with `<`. It can be added later without breaking anything |
| `<T>` after the name | As in TypeScript, C# and Rust, and as in `List<T>` | Java puts it first: `<T> void reverse(...)`. The compiler can name the Mote form in its error |
| No `<...>` in calls | There is one way to write a call, and `a < b` stays easy to read | `empty<String>()`, needed only where no type is expected |
| Only names of functions can be passed | No lifetimes, and no new kind of value that owns something | Closures, which `ROADMAP.md` leaves open |

## 5. How it is built

Three stages, each useful alone. After any of them the work can stop:

| Stage | Brings | State |
|---|---|---|
| 1 | Functions with `<T>` and `<key T>`, and `std/lists` with `reverse`, `indexOf`, `contains` and `unique` | done |
| 2 | Functions as arguments, and then `lists.sortBy` | done |
| 3 | Structs and enums with `<T>`, and then `std/sets` | after a test with AIs |

**Each type, and each function that is given, gets its own copy.** `reverse` for `List<int>` and for `List<Item>` are two functions in the
program. They are as fast as if they were written by hand, and the cost is a larger file.

**The copies are made in the tree, not in the generator.** The first plan was that the generator replaces `T` wherever
it reads a type. One forgotten place would have given wrong machine code and no error. Instead, `check/instances.mt` copies
the function with the type in place of `T`, and the copy is checked like any other function. Every expression then has one
fixed type, as before, and the generator hardly changed.

**A function that is given is filled in the same way.** In the copy of `sortBy` for `cheaper`, `before(...)` simply calls
`cheaper`. So no addresses are passed or called, and the checker knows exactly what a contract calls.

- **Checking twice is also a safety net.** If the copy has an error that the function did not have, the compiler stops.
- **Numbers in place of `T`.** `T` is owned, but an `int` is copied. So `for (T x : items)` takes the list, while the same
  loop over `int` values leaves it. The copy of such a loop is marked, so that the checker and the generator both take it.
- **Programs without an end.** `f<T>` can call itself with `List<T>`, then `List<List<T>>`, and so on. At 1000 copies the
  compiler stops with an error that names the call.

## 6. What was decided

| | Question | Decision |
|---|---|---|
| 1 | Build this now, or test Mote with AIs first? | Stages 1 and 2 now, then test before stage 3. Sorting structs is the gap that everyday programs meet most, and without it a test would partly measure the missing library |
| 2 | Is a function checked once for every `T`? | Yes |
| 3 | Is `key` the only mark? | Yes, at first |
| 4 | Can only the names of functions be passed? | Yes. Closures can come later without breaking this |
| 5 | `<T>` after the name, or before the type as in Java? | After the name |

**Not part of this:** fields that only the module of a struct can use. All fields of a public struct can be used today, so
a library cannot protect, for example, a list that it keeps in order. `Set` does not need this, but other types will.
