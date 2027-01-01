"""The inputs of the trial tasks: three examples, then ten hidden ones. `agree.py` works out the answers."""
import random

r = random.Random(20261231)
letters = 'abcdefghijklmnopqrstuvwxyz'


def grid(rows, cols, top=99):
    return f'{rows} {cols}\n' + ''.join(' '.join(str(r.randint(-top, top)) for _ in range(cols)) + '\n'
                                        for _ in range(rows if cols else 0))


def lines(*items):
    return ''.join(i + '\n' for i in items)


spiral = ['3 4\n1 2 3 4\n5 6 7 8\n9 10 11 12\n', '2 2\n-1 5\n0 7\n', '0 3\n', '1 1\n42\n', '1 6\n1 2 3 4 5 6\n',
          '5 1\n5\n4\n3\n2\n1\n', '4 0\n', '0 0\n', grid(3, 3), grid(6, 3), grid(3, 7), grid(50, 50, 10**9),
          grid(49, 50)]

roman = [lines('14', 'MCMXCIV', '4000', 'IIII'), lines('IC', '-5', '3999', 'VII'), '', lines('0', '1', '2', '3'),
         lines('IVI', 'VX', 'LL', 'DCD', 'XXXX', 'CMC', 'MMMM'), lines('MMMCMXCIX', '444', '999', '49'),
         lines('ABC', 'HELLO', 'I', 'M'), lines('10000000000', '-1', '3998'),
         lines('XCIX', 'XCX', 'CDXLIV', 'CMXCIX', 'IXX', 'XIX'), lines(*map(str, range(1, 200))),
         lines(*(str(r.randint(-100, 4500)) for _ in range(300))), lines('IIV', 'VV', 'VIV', 'XLX', 'LC', 'DM'),
         lines(*(''.join(r.choice('IVXLCDM') for _ in range(r.randint(1, 4))) for _ in range(300)))]


def brackets_of(items):
    return lines(str(len(items)), *items)


brackets = [brackets_of(['a(b[c]d)e', 'if (x] {', 'f({[']), brackets_of(['', ')']), '0\n',
            brackets_of(['no brackets', '  ', '']), brackets_of(['((((((((((', '))))']),
            brackets_of(['(]', '(a)]', '[(])', '{[()]}{']), brackets_of(['']), brackets_of(['"(" \\ <>', "it's (fine)"]),
            brackets_of(['(' * 200 + ')' * 200, '[' * 150 + ']' * 149]), brackets_of(['()' * 100 + ']']),
            brackets_of(['  )', '(  ', '{ ] }']),
            brackets_of([''.join(r.choice('()[]{}ab') for _ in range(r.randint(0, 8))) for _ in range(100)]),
            brackets_of([''.join(r.choice('([{') for _ in range(r.randint(0, 30))) for _ in range(50)])]


def bank(count, names, top):
    out = []
    for _ in range(count):
        c = r.choice(['open', 'deposit', 'transfer', 'transfer', 'transfer', 'close'])
        a, b, n = r.choice(names), r.choice(names), str(r.randint(1, top))
        out.append({'open': f'open {a} {n}', 'deposit': f'deposit {a} {n}', 'transfer': f'transfer {a} {b} {n}',
                    'close': f'close {a} {b}'}[c])
    return lines(*out)


accounts = [lines('open ann 100', 'open bob 50', 'transfer ann bob 30', 'transfer bob ann 500', 'deposit eve 5'),
            lines('open zoe 10', 'open al 7', 'close zoe al', 'deposit zoe 1'), '',
            lines('deposit a 1', 'transfer a b 1', 'close a b'), lines('open a 5', 'open a 6', 'close a a'),
            lines('open a 5', 'transfer a a 5', 'transfer a a 6'), lines('open a 5', 'open b 1', 'transfer a b 5', 'close b a'),
            lines('open a 5', 'transfer a x 1', 'transfer x a 1', 'close x a', 'close a x'),
            lines('open a 1000000000', 'deposit a 1000000000', 'deposit a 1000000000', 'deposit a 1000000000'),
            lines('open a 1', 'open b 2', 'close a b', 'open a 9'), lines('open ab 1', 'open b 2', 'open a 3', 'open aa 4'),
            bank(400, ['a', 'bo', 'cy', 'dee', 'el'], 100), bank(2000, [a + b for a in 'xyz' for b in 'abcd'], 10**9)]


def playlist_of(start, count, limit):
    out = [' '.join(map(str, [start] + [r.randint(-99, 99) for _ in range(start)]))]
    for _ in range(count):
        p, q = r.randint(0, limit), r.randint(0, limit)
        out.append(r.choice([f'insert {p} {r.randint(-99, 99)}', f'remove {p}', f'move {p} {q}',
                             f'reverse {min(p, q)} {max(p, q)}', 'undo', 'undo']))
    return lines(*out)


playlist = [lines('3 5 6 7', 'insert 2 9', 'move 1 4', 'undo', 'remove 9', 'reverse 1 3'),
            lines('1 4', 'remove 1', 'undo', 'undo'), lines('0', 'insert 1 -3', 'insert 3 1'), '2 1 2\n',
            lines('0', 'undo', 'remove 1', 'move 1 1', 'reverse 1 1'), lines('3 1 2 3', 'insert 4 4', 'insert 6 5', 'insert 0 5'),
            lines('3 1 2 3', 'move 2 2', 'undo', 'undo'), lines('4 1 2 3 4', 'reverse 3 2', 'reverse 2 4', 'undo', 'move 4 1'),
            lines('3 1 2 3', 'remove 1', 'remove 1', 'remove 1', 'undo', 'undo', 'undo', 'undo'),
            lines('3 1 2 3', 'remove 1', 'undo', 'insert 1 8', 'undo', 'undo'), lines('2 7 7', 'remove -1', 'move 1 -1', 'undo'),
            playlist_of(6, 300, 8), playlist_of(1000, 1000, 1010)]

wild = [''.join(r.choice('ab') for _ in range(r.randint(1, 7))) for _ in range(300)]
wildcard = [lines('a*c abbbc', 'a?c ac', '* x'), lines('ab ab', 'ab abc'), '', lines('? a', '? ab', '?? a'),
            lines('*a a', 'a* a', '*a* b', '** z'), lines('a*b*c aXbYc'.replace('X', 'x').replace('Y', 'y'), 'a*b*c acb'),
            lines('*ab aab', '*ab abab', 'ab* aab'), lines('*?*? a', '*?*? ab'), lines('abc ab', 'ab b', 'b ab'),
            lines('*' * 2000 + ' ' + 'a' * 2000), lines('a*' * 999 + 'b ' + 'a' * 2000, 'a*' * 999 + 'b ' + 'a' * 1999 + 'b'),
            lines(*(f'{"".join(r.choice("ab*?") for _ in range(r.randint(1, 6)))} {w}' for w in wild)),
            lines('*aab*aab* ' + 'a' * 1000 + 'b' + 'a' * 999)]


def any_json(depth):
    k = r.randint(0, 9 if depth else 5)
    s = lambda: r.choice(['', ' ', '\n ', '  '])
    if k < 6:
        return s() + r.choice(['true', 'false', 'null', '0', '-17', '123456789012345', '"a b"', '""', '"{,}"']) + s()
    items = [any_json(depth - 1) for _ in range(r.randint(0, 4))]
    if k < 8:
        return s() + '[' + (','.join(items) or s()) + ']' + s()
    return s() + '{' + (','.join(f'{s()}"{r.choice("xyz")}"{s()}:{i}' for i in items) or s()) + '}' + s()


json = ['{"name":"pen","sizes":[1,2],"extra":{}}\n', '[1, 2,]\n', '  "a: b"  \n', '', '[]\n', '[[],{},[[]]]\n',
        '{"a":1,"a":2}\n', '[01]\n', '[1 2]\n', '"back\\\\slash"\n', '{"a":-0}\n', '[' * 100 + ']' * 100 + '\n',
        '[' + any_json(6) + ',' + any_json(6) + ',' + any_json(6) + ']\n']

table = [lines('name|price|note', 'pen|250|blue', 'book|1200', 'ink | 90|  dark red '), lines('a|b', 'x|1', 'y|-'),
         lines('only'), lines('n', '5', '-12', '100'), lines('a|b|c', '||', '1||3'), lines('long name|x', 'a|1', 'b|22'),
         lines('a|b', '|7', 'z|'), lines('x|y', '1|2', '3|4.5'), lines('p|q|r', '1', '2|3', ''.join(['|', '|', '6'])),
         lines('a b | c', ' d  e |+5', 'f|6'), lines('v|w', '00|1', '-5|1-2', '7|3'),
         lines('name|m|n', *(f'{"".join(r.choice(letters) for _ in range(r.randint(0, 9)))}|{r.randint(-10**6, 10**6)}|'
                             f'{r.choice(["", str(r.randint(0, 99))])}' for _ in range(60))),
         lines('a|b', *(f'{r.choice(["x", ""])}|{r.choice(["", "yy"])}' for _ in range(20)))]
