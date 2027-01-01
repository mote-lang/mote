The first line of the input has two different rules for sorting, separated by one space. Each rule is `+` or `-`, directly followed by `name`, `age` or `points`. `+` sorts from small to large, and `-` from large to small. Names are compared in alphabetical order.

Each further line is the record of one person: the name in small letters, the age from 0 to 120 and the points from -1000 to 1000, separated by one space. There are at most 1000 records, and possibly none. Several records can have the same name, or be completely equal.

Sort the records by the first rule. Records that are equal in it are sorted by the second rule. Records that are equal in both stay in the order of the input.

Print the sorted records, one on each line, in the same form as in the input. Then print `first: ` followed by the names of all people whose records are equal to the first record in both rules, the first one included, in the sorted order and separated by one space. If there are no records, print only `first: none`.
