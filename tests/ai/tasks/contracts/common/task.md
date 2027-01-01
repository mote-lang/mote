The input has two lists of whole numbers, each on one line. A line starts with the count N, from 0 to 200, followed by N numbers from -1000 to 1000, all separated by one space.

A common part of the two lists is what remains of both after taking out any of their numbers, without changing the order of the others. The numbers that remain do not have to be next to each other.

Find the longest common part. If there are several, take the one that comes first in the first list: its first number stands as early as possible in the first list, then its second number as early as possible, and so on.

Print its length on one line. On the next line, print its numbers separated by one space, or `empty` if there are none.
