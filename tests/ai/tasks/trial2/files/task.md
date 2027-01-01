Write a small file system that is kept in memory. At first it has only the root folder `/`, which is empty and is the current folder. Each line of the input is one command. There are no empty lines, but the input can be completely empty.

**Paths.** A path that starts with `/` starts at the root, and any other at the current folder. Its parts are separated by one `/`, and it never ends with `/`, except for `/` itself. A part is a name, `.` for the same folder, or `..` for the folder above. The folder above the root is the root. Names have small letters, digits and dots, and are never `.` or `..`. Every part before the last must lead to a folder that exists, also when `..` follows it: if `a` does not exist, `a/../b` is an error.

**Commands that change something:**
- `mkdir P` makes an empty folder. An error if something is there already.
- `write P TEXT` makes a file with this text, or replaces the text of a file. TEXT is the rest of the line after one space, with at least one character. An error if P is a folder.
- `rm P` removes a file, or a folder with everything in it. An error if P does not exist, or if it is the current folder or a folder that the current one is in.
- `mv A B` moves a file or folder. `cp A B` copies a file, or a folder with everything in it.
  - If B is a folder that exists, the result is placed in it, with the last name of A. Otherwise the result is placed at B, and nothing may exist there.
  - An error if A does not exist, or if something with the resulting name is already in the folder where it would be placed.
  - `mv` is an error if A is the current folder or a folder that the current one is in, or if the result would be placed in A itself or in a folder somewhere below A.
  - `cp` can place the copy of a folder inside that same folder. The copy then has what A had before the command.
  - The last name of A is the name of the file or folder that A leads to, also if A ends with `.` or `..`. The root cannot be moved or copied.
- `undo` takes back the last command of this group that succeeded and was not taken back already, and that is not an `undo` itself. Several in a row go further and further back. An error if there is none. It is also an error if the current folder would not exist afterwards; the command then stays the next one to be taken back. `undo` never changes the current folder.

For all commands of this group: when the last part of a path is the place of something new, it must be a name and not `.` or `..`.

**Commands that only look:**
- `cd P` makes P the current folder. An error if it is not a folder. `undo` does not take it back.
- `pwd` prints the full path of the current folder.
- `cat P` prints the text of a file. An error if it is not a file.
- `ls P` prints the names in a folder, one on each line, sorted by the codes of their characters. Folders have `/` after the name, which does not count for the sorting. For an empty folder it prints `(empty)`. For a file it prints the last name of P. An error if P does not exist.
- `size P` prints how many characters all texts in P and below it have together. P can be a file or a folder. An error if it does not exist.
- `find NAME` prints the full path of everything with exactly this name, in the whole file system, one on each line, sorted by the codes of the characters of the whole path. If there is nothing, it prints `(none)`.

For every error, print one line `error` and change nothing. Commands that change something print nothing when they succeed, and `cd` neither. There are at most 1000 commands.
