Each line of the input has a pattern and a text, separated by one space. Both have at least one character and at most 2000. The text has only small letters. The pattern has small letters, `*` and `?`. There are no empty lines, but the input can be completely empty.

- `*` stands for any number of letters, also none.
- `?` stands for exactly one letter.
- A letter stands for itself.

For each line, print `yes` if the pattern fits the whole text, and `no` otherwise. At the end, print `matches M`, where M is how many lines had the answer `yes`.
