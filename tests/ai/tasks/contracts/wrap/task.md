The first line of the input has a width W, from 1 to 100. After it comes a text of any number of lines, possibly none. Every character is a printable ASCII character. A word is any number of characters that are not spaces. Words are separated by one or more spaces or by the end of a line, and lines can also start or end with spaces.

A paragraph is one or more lines that follow each other and have at least one word each. Paragraphs are separated by one or more lines without any word. Such lines can also come before the first paragraph and after the last one.

Print each paragraph again in lines of at most W characters. Put as many words on each line as fit, separated by one space, before starting the next line. If a word is longer than W, it starts on a new line, and is cut into pieces of W characters. Each piece is on a line of its own, and the last piece can be shorter. If the last piece is shorter than W, the next words continue on its line, if they fit.

Print one empty line between two paragraphs. If there are no words at all, print nothing.
