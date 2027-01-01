Each line of the input is one command about bank accounts. Names have only small letters, and amounts are whole numbers from 1 to 1000000000. There are no empty lines, but the input can be completely empty.

- `open NAME AMOUNT` opens an account with this amount in it. It is refused if the account exists already.
- `deposit NAME AMOUNT` adds the amount. It is refused if the account does not exist.
- `transfer FROM TO AMOUNT` moves the amount from one account to another. It is refused if one of them does not exist, or if FROM has less than the amount. FROM and TO can be the same account; the same rules apply, and the amount in it stays the same.
- `close NAME TO` closes the account NAME and adds everything in it to the account TO. It is refused if one of them does not exist, or if both are the same.

A refused command changes nothing. For each refused command, print `line L refused`, where L is the number of its line, starting at 1.

After all commands, print each account that is still open as `NAME AMOUNT`, in alphabetical order of the names. At the end, print `total T`, where T is the sum of all amounts.
