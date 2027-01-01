Write an interpreter for a small language. The input is a program in it. Run it, and print what it prints.

**Words.** Names have small letters. Numbers are whole numbers in digits. Text is written between `"`, and has printable ASCII characters except `"` and `\`. `true`, `false`, `let`, `print`, `if`, `else`, `while`, `return` and `fn` are not names. Spaces and line ends separate words and are otherwise ignored. A `#` outside a text starts a comment, up to the end of the line. Programs never break the rules of the grammar.

**Grammar.** `[ ]` after a word of the grammar below means the characters themselves, and `...` means repeated any number of times.
- A program is any number of statements and functions.
- A function is `fn NAME(NAME, ...) { statements }`, with any number of parameters, also none. Functions are only declared outside all braces, and can be called before the place where they are declared. Two functions never have the same name, and none has the name of a built-in function.
- Statements: `let NAME = E;`, `NAME = E;`, `E[E] = E;`, `print E;`, `if E { ... }`, `if E { ... } else { ... }`, `while E { ... }`, `return E;` and `E;`. `return` is only used inside functions.
- Expressions `E`, from the weakest to the strongest: `||`, then `&&`, then `==` `!=`, then `<` `<=` `>` `>=`, then `+` `-`, then `*` `/` `%`, then `!` and `-` in front of an expression, then a call `NAME(E, ...)` and an index `E[E]`. Operators of equal strength are calculated from left to right. Parentheses work as usual. A list is written `[E, ...]`.

**Values** are numbers, booleans, texts and lists. Numbers always stay between -2^53 and 2^53. **Lists are shared:** assigning a list, passing it to a function or storing it in another list does not copy it, and a change is seen everywhere. Each time a list expression `[...]` is calculated, it makes a new list.

**Names.** `let` makes a new variable in the current block, and hides a variable of the same name from outside the block. A second `let` of the same name in the same block replaces the value. Every pair of braces is a block, and each pass of a loop starts with a new one. `NAME = E` changes the innermost variable of that name. A function can use its parameters, its own variables and the variables made by `let` outside all braces, but not the variables of its caller. Its parameters and the statements directly in its braces are in the same block. Functions are not values, and a variable may have the name of a function.

**Calculating.** Everything is calculated from left to right.
- `+` adds two numbers, or joins two texts. `-` `*` `/` `%` need two numbers. `/` rounds towards zero, and `%` is the matching rest: `-7 / 2` is `-3` and `-7 % 2` is `-1`.
- `<` `<=` `>` `>=` compare two numbers, or two texts by the codes of their characters.
- `==` and `!=` compare any two values. Values of different kinds are not equal. Two lists are only equal if they are the same shared list.
- `&&` and `||` need booleans, and calculate the right side only if the left side does not decide. `!`, `if` and `while` need a boolean.
- An index counts from 0. It works on lists and texts; from a text it gives a text of one character. Only items of lists can be assigned. In `E[E] = E;`, the three expressions are calculated from left to right, and all of them before anything is checked.
- A function that ends without `return` gives the number 0.

**Built-in functions:** `len(x)` is the length of a list or text. `push(list, x)` adds x to the end of the list and gives its new length. `pop(list)` takes out the last item and gives it. `str(x)` gives the text that `print x` would print.

**Printing.** `print` writes the value and a line end. Texts are printed as they are, booleans as `true` and `false`, and lists as `[1, "a", [true]]`: inside a list, texts have quotes. No list that is printed contains itself.

**Errors.** When something is not allowed, print `error: KIND` on a line and end the program normally. Everything printed before stays. The kinds are:
- `name`: a variable or function that does not exist, also in an assignment. For a call, this is checked before the arguments are calculated.
- `arguments`: a call with the wrong number of arguments. This is checked after the name and before the arguments are calculated.
- `type`: a value of a kind that is not allowed there. An operator with two sides checks its types after both were calculated, except `&&` and `||`, which check the left side first.
- `zero`: division by zero, with `/` or `%`.
- `index`: an index outside the list or text, or `pop` of an empty list. The types are checked first.

Programs do not call functions more than 500 levels deep, and do not need more than one million steps.
