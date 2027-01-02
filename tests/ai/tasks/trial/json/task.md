The input is meant to be one value in a small form of JSON. Print it again with regular spacing, or print `invalid` if it does not follow these rules:

- A value is an object, an array, a string, a number, `true`, `false` or `null`.
- An object is `{`, then any number of members separated by `,`, then `}`. A member is a string, `:` and a value.
- An array is `[`, then any number of values separated by `,`, then `]`.
- There is no `,` before the first or after the last member or value.
- A string is `"`, then any number of printable ASCII characters except `"` and `\`, then `"`. There are no escapes, so a `\` is never allowed.
- A number is a whole number of at most 15 digits, possibly with `-` in front. It does not start with `0`, except for `0` itself. `-0` is not allowed.
- Spaces and line ends can stand before and after every value and every one of `{ } [ ] , :`, but not inside a number or a word. Inside a string, a space is an ordinary character.
- Nothing but spaces and line ends can follow the value. An input without a value is invalid.

Values are at most 100 levels deep.

To print a value with regular spacing:
- Every member of an object and every value of an array is on a line of its own, with two more spaces in front than the line where its object or array starts. Each of these lines except the last ends with `,`.
- The closing `}` or `]` is on a line of its own, with as many spaces in front as the line where the object or array starts.
- A member is the string, `:`, one space and the value. Members keep their order, and a name that appears twice is printed twice.
- An empty object is `{}` and an empty array is `[]`.
