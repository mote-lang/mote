Each line of the input has either a whole number in digits, possibly with a minus sign, or a word of capital letters. There are no empty lines, but the input can be completely empty.

For each line, print one line:
- For a number from 1 to 3999, print it as a Roman numeral, in the usual shortest form (4 is IV, 9 is IX, 40 is XL, 90 is XC, 400 is CD, 900 is CM).
- For a word that is the usual form of a number from 1 to 3999, print that number in digits.
- For anything else, print `bad`. A word such as IIII or IC is bad, because it is not the usual form of a number.

At the end, print `sum S`, where S is the sum of the values of all lines that were not bad.
