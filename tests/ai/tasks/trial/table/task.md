The input is a table. The first line has the names of the columns, and each further line is one row. Cells are separated by `|`. Remove the spaces at both ends of every cell; spaces inside it stay. There are at least one column and no empty lines, and every character is a printable ASCII character. Names of columns are never empty. A row can have fewer cells than there are columns, and the missing ones are then empty. It never has more.

Print the table with its columns aligned:
- Each column is as wide as its longest cell, the name included. Columns are separated by two spaces.
- A column holds numbers if at least one of its cells below the name is not empty, and all of its cells below the name that are not empty are whole numbers: digits, possibly with `-` in front. All cells of such a column, the name included, are aligned to the right. All other columns are aligned to the left.
- After the names, print a line that has as many `-` in each column as the column is wide, again separated by two spaces.
- No line ends with spaces: remove those that would be at its end. A row whose cells are all empty gives an empty line.

At the end, print one line for each column that holds numbers, from left to right: its name, `: ` and the sum of its numbers.
