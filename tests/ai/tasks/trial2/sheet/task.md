Write a small spreadsheet. A cell is named by a column, one capital letter from A to Z, and a row, a whole number from 1 to 999, such as `B12`. At first all cells are empty. Each line of the input is one command. There are no empty lines, but the input can be completely empty.

**Commands:**
- `set CELL CONTENT` stores the content in the cell. The content is the rest of the line, and starts directly after one space:
  - A whole number, with digits and possibly `-` in front, is a number.
  - If it starts with `=`, it is a formula.
  - Anything else is a text. It has at least one printable ASCII character, and can have spaces inside, but not at its ends.
- `clear CELL` makes the cell empty.
- `insert N` adds an empty row, so that it is then row N. The old row N and all rows below it move down by one. Rows never move beyond 999.
- `delete N` takes out row N with its cells. All rows below it move up by one.
- `get CELL` prints the value of the cell.
- `show CELL` prints the content of the cell: the number without needless zeros, the text, or the formula without any spaces. For an empty cell it prints an empty line.

**Formulas.** After the `=` comes an expression of whole numbers in digits, cells, the operators `+ - * /`, a `-` in front of an expression, parentheses, and the functions `SUM(CELL:CELL)`, `COUNT(CELL:CELL)` and `MAX(CELL:CELL)`. Spaces can stand between any two parts. `*` and `/` are stronger than `+` and `-`, a `-` in front is stronger than both, and operators of equal strength are calculated from left to right. `/` rounds towards zero. In a range, the first cell is never below or to the right of the second one. Formulas never break these rules. Numbers in a formula are written without needless zeros.

**Moving.** When a row is inserted or deleted, the formulas in all cells change so that they still mean the same cells:
- After `insert N`, every row in a formula that is N or more becomes one more. This is so for single cells and for both ends of a range.
- After `delete N`, a single cell in row N becomes `#REF` in the formula. A range whose two ends are both in row N becomes `#REF`, so that the formula has for example `SUM(#REF)`. If only the first end is in row N, it stays at N, which is now the next row. If only the second end is in row N, it becomes N-1. All rows greater than N become one less. A `#REF` stays forever.

**Values.** The value of a number or a text is itself, and an empty cell prints as an empty line. The value of a formula is a number or an error. It always uses the present values of the other cells. These are the rules, where the first that fits decides:
1. A formula depends on all cells named in it, and on all cells in its ranges, and through their formulas on further cells. If it depends on itself in this way, or on any cell that depends on itself, its value is `#CYCLE`.
2. Otherwise the formula is calculated from left to right, and its value is the first error found. A `#REF` in the formula gives the error `#REF`. A cell that has an error gives that error. A single cell with a text gives `#TEXT`. An empty single cell counts as 0. Both sides of an operator are calculated before the operator itself, and dividing by 0 then gives `#DIV`.
3. A range is read row by row from the top, and each row from left to right. `SUM` adds its numbers, `COUNT` counts them, and `MAX` gives the largest. Texts and empty cells in it are ignored. The first cell with an error gives that error, for `COUNT` too. `MAX` without any number is 0.

All numbers stay between -2^53 and 2^53. There are at most 500 commands, and a range has at most 2000 cells.
