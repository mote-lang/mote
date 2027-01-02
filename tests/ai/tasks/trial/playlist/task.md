The first line of the input has a count N, from 0 to 1000, followed by N whole numbers on the same line, all separated by one space. This is a list. Positions in the list start at 1.

Each further line is one command. There can be up to 1000, or none.

- `insert P X` puts the number X into the list so that it is then at position P. P can be from 1 to the length of the list plus 1.
- `remove P` takes out the number at position P.
- `move P Q` takes out the number at position P, and puts it back so that it is then at position Q.
- `reverse P Q` turns around the part from position P to position Q, both included. P must not be greater than Q.
- `undo` takes back the last command that changed the list and was not taken back already. Several in a row go further and further back.

Except for `insert`, a position must be from 1 to the length of the list. All numbers in the commands are whole numbers, possibly negative.

After each command, print one line with the whole list, separated by one space, or `empty` if it has no numbers. If a position is not allowed, or there is nothing to undo, print `invalid` instead. Such a command changes nothing, and `undo` passes over it. An allowed command counts for `undo` even if the list looks the same after it.
