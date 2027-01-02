The first line of the input has a whole number N, from 0 to 100. Then follow N lines of text, which can be empty. Every character is a printable ASCII character.

In each line, look only at the brackets `(`, `)`, `[`, `]`, `{` and `}`. Every other character counts for positions, but is otherwise ignored. A closing bracket must match the last opening bracket that is still open.

For each line, print one line:
- `ok` if all brackets match.
- `wrong at P` if there is a closing bracket that does not match. P is the position of the first one, where the first character of the line has position 1.
- `missing S` if no closing bracket is wrong, but some brackets are still open at the end. S is the text of the closing brackets that would complete the line, in the order in which they must be added.
