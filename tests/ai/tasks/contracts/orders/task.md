The first line of the input has the number of customers N, from 0 to 100. Then follow N lines, each with the number of a customer, from 1 to 10000, and the name in small letters, separated by one space. All numbers are different, but several customers can have the same name.

Each line after that is one order: the number of a customer and an amount from 1 to 1000000, separated by one space. There are at most 1000 orders, and possibly none. An order is unknown if no customer has this number.

Print one line for each customer: the name, the count of orders, their total amount and the largest single amount, separated by one space. The last two are 0 for a customer without orders. Customers with a larger total come first. Among equal totals, they are sorted by name in alphabetical order, and then by their number from small to large.

Then print one line `unknown C` for each customer number C that appears in unknown orders, once for each number, in the order in which they first appear. At the end, print `sum S`, where S is the total of all orders that are not unknown.
