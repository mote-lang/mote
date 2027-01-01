"""Small random inputs for the 20 tasks of the test of contracts. Each function takes a random generator and returns one
input that its task allows. They are small, so that unusual cases are common and every check is fast."""
import random

ALL = {}


def task(f):
    ALL[f.__name__] = f
    return f


def lines(items):
    return ''.join(i + '\n' for i in items)


def some(r, most):
    """A count that is often small."""
    return r.randint(0, r.choice([2, most // 2, most]))


@task
def common(r):
    top = r.choice([2, 4, 9])
    def one():
        n = some(r, 10)
        return ' '.join(map(str, [n] + [r.randint(-1, top) for _ in range(n)]))
    return lines([one(), one()])


def solutions(g, most):
    """Counts the solutions of a sudoku, up to `most`."""
    best = None
    for i in range(81):
        if g[i]:
            continue
        y, x = divmod(i, 9)
        used = {g[y * 9 + k] for k in range(9)} | {g[k * 9 + x] for k in range(9)} | {
            g[(y // 3 * 3 + k // 3) * 9 + x // 3 * 3 + k % 3] for k in range(9)}
        can = [d for d in range(1, 10) if d not in used]
        if best is None or len(can) < len(best[1]):
            best = i, can
    if best is None:
        return 1
    count = 0
    for d in best[1]:
        g[best[0]] = d
        count += solutions(g, most - count)
        if count >= most:
            break
    g[best[0]] = 0
    return count


@task
def sudoku(r):
    digits = r.sample(range(1, 10), 9)
    def order():
        return [b * 3 + k for b in r.sample(range(3), 3) for k in r.sample(range(3), 3)]
    ys, xs = order(), order()
    g = [digits[(y * 3 + y // 3 + x) % 9] for y in ys for x in xs]
    wanted = r.choice([0, 3, 20, 40, 50])
    for i in r.sample(range(81), 81):
        if wanted == 0:
            break
        keep, g[i] = g[i], 0
        if solutions(g, 2) > 1:
            g[i] = keep
        else:
            wanted -= 1
    if r.random() < .3:  # one digit is changed or added, and there is no solution, or still exactly one
        h = g[:]
        h[r.randrange(81)] = r.randint(1, 9)
        if solutions(h[:], 2) < 2:
            g = h
    text = ''.join(str(d or '.') for d in g)
    return lines(text[i:i + 9] for i in range(0, 81, 9))


@task
def weight(r):
    n = some(r, 9)
    w = r.choice([0, 5, 20, 20, 60])
    return lines([f'{w} {n}'] + [f'{r.randint(0, 12)} {r.randint(0, r.choice([5, 100]))}' for _ in range(n)])


@task
def queue(r):
    names = ['a', 'b', 'c', 'ab', 'z'][:r.randint(1, 5)]
    top = r.choice([1, 3, 20])
    out = []
    for _ in range(some(r, 20)):
        c = r.choice(['add', 'add', 'add', 'change', 'leave', 'next'])
        n, p = r.choice(names), r.randint(-1, top)
        out.append({'add': f'add {n} {p}', 'change': f'change {n} {p}', 'leave': f'leave {n}', 'next': 'next'}[c])
    return lines(out)


@task
def jobs(r):
    names = r.sample(['a', 'b', 'c', 'ab', 'ba', 'd', 'z', 'x'], r.randint(1, 8))
    out = [' '.join(names)]
    for _ in range(some(r, 9)):
        a, b = r.choice(names), r.choice(names)
        out.append(f'{a} {b}' if r.random() < .15 or names.index(a) < names.index(b) else f'{b} {a}')
    return lines(out)


@task
def records(r):
    one, two = r.sample(['name', 'age', 'points'], 2)
    return lines([f'{r.choice("+-")}{one} {r.choice("+-")}{two}'] + [
        f'{r.choice(["a", "b", "ab"])} {r.choice([5, 20, 100])} {r.randint(-1, 2) * 10}' for _ in range(some(r, 10))])


@task
def orders(r):
    ids = r.sample(range(1, 13), r.randint(0, 5))
    return lines([str(len(ids))] + [f'{i} {r.choice(["bo", "al", "cy"])}' for i in ids] + [
        f'{r.choice(ids) if ids and r.random() < .75 else r.randint(1, 13)} {r.choice([5, 10, r.randint(1, 99)])}'
        for _ in range(some(r, 10))])


@task
def stock(r):
    names = ['a', 'b', 'ab'][:r.randint(1, 3)]
    return lines(f'{r.choice(["deliver", "sell", "sell", "return"])} {r.choice(names)} {r.randint(1, 5)}'
                 for _ in range(some(r, 16)))


@task
def wrap(r):
    out = []
    for _ in range(some(r, 7)):
        if r.random() < .3:
            out.append(r.choice(['', '', '   ']))
        else:
            words = [''.join(r.choice('ab.') for _ in range(r.choice([1, 2, 3, 4, 9, 13]))) for _ in range(r.randint(1, 5))]
            out.append(r.choice(['', '', ' ']) + r.choice([' ', ' ', '  ']).join(words) + r.choice(['', '', ' ']))
    return lines([str(r.choice([1, 3, 4, 8, 12, 20]))] + out)


@task
def spiral(r):
    rows, cols = some(r, 6), some(r, 6)
    return lines([f'{rows} {cols}'] + [' '.join(str(r.randint(-9, 99)) for _ in range(cols))
                                       for _ in range(rows if cols else 0)])


def numeral(n):
    out = ''
    for v, s in ((1000, 'M'), (900, 'CM'), (500, 'D'), (400, 'CD'), (100, 'C'), (90, 'XC'), (50, 'L'), (40, 'XL'),
                 (10, 'X'), (9, 'IX'), (5, 'V'), (4, 'IV'), (1, 'I')):
        while n >= v:
            out, n = out + s, n - v
    return out


@task
def roman(r):
    def one():
        k = r.random()
        if k < .35:
            return str(r.choice([0, -1, 1, 4, 9, 3999, 4000, 5000, r.randint(1, 3999), r.randint(1, 3999)]))
        if k < .7:
            return numeral(r.choice([r.randint(1, 50), r.randint(1, 3999)]))
        if k < .85:
            s = numeral(r.randint(1, 3999))
            i = r.randrange(len(s))
            return s[:i] + r.choice('IVXLCDM') + s[i:]
        return ''.join(r.choice('IVXLCDMA') for _ in range(r.randint(1, 4)))
    return lines(one() for _ in range(some(r, 8)))


@task
def brackets(r):
    def one():
        out, open_ = '', []
        for _ in range(some(r, 10)):
            k = r.random()
            if k < .4:
                open_.append(r.choice(['()', '[]', '{}']))
                out += open_[-1][0]
            elif k < .75 and open_:
                out += open_.pop()[1]
            elif k < .82:
                out += r.choice(')]}')
            else:
                out += r.choice('ab <"')
        return out
    items = [one() for _ in range(some(r, 6))]
    return lines([str(len(items))] + items)


@task
def accounts(r):
    names = ['a', 'b', 'ab', 'z'][:r.randint(1, 4)]
    out = []
    for _ in range(some(r, 16)):
        a, b, n = r.choice(names), r.choice(names), r.randint(1, 9)
        out.append(r.choice([f'open {a} {n}', f'open {a} {n}', f'deposit {a} {n}', f'transfer {a} {b} {n}',
                             f'transfer {a} {b} {n}', f'close {a} {b}']))
    return lines(out)


@task
def playlist(r):
    n = some(r, 5)
    out = [' '.join(map(str, [n] + [r.randint(-3, 9) for _ in range(n)]))]
    for _ in range(some(r, 12)):
        p, q = r.randint(0, 6), r.randint(0, 6)
        out.append(r.choice([f'insert {p} {r.randint(-3, 9)}', f'insert {p} {r.randint(-3, 9)}', f'remove {p}',
                             f'move {p} {q}', f'reverse {min(p, q)} {max(p, q)}', f'reverse {p} {q}', 'undo', 'undo']))
    return lines(out)


@task
def json(r):
    def s():
        return r.choice(['', '', '', ' ', '\n', '  '])
    def value(depth):
        k = r.randint(0, 9 if depth else 5)
        if k < 6:
            return s() + r.choice(['true', 'false', 'null', '0', '-17', '12', '"a b"', '""', '"{,}"']) + s()
        items = [value(depth - 1) for _ in range(r.randint(0, 3))]
        if k < 8:
            return s() + '[' + (','.join(items) or s()) + ']' + s()
        return s() + '{' + (','.join(f'{s()}"{r.choice("xy")}"{s()}:{i}' for i in items) or s()) + '}' + s()
    text = value(r.randint(0, 3))
    if r.random() < .35:
        i = r.randint(0, len(text))
        text = text[:i] + r.choice(['', ',', '0', '-', '"', '}', ']', ':', '\\', 'x', '[']) + text[i + r.randint(0, 1):]
    return text + '\n'


@task
def table(r):
    cols = r.randint(1, 3)
    kind = [r.choice(['number', 'text', 'mixed', 'empty']) for _ in range(cols)]
    def cell(k):
        v = {'number': ['5', '-12', '100', '7', ''], 'text': ['ab', 'a b', 'long one', ''],
             'mixed': ['5', 'x', '-', '3-4', ''], 'empty': ['']}[k]
        return r.choice(['', '', ' ']) + r.choice(v) + r.choice(['', '', ' '])
    rows = ['|'.join(r.choice(['a', 'name', ' b c ']) for _ in range(cols))]
    for _ in range(some(r, 6)):
        row = '|'.join(cell(k) for k in kind[:r.randint(1, cols)])
        rows.append(row or 'x')
    return lines(rows)


@task
def wildcard(r):
    def one():
        text = ''.join(r.choice('ab') for _ in range(r.randint(1, 6)))
        if r.random() < .6:  # a pattern made from the text, which often fits
            p = ''.join(r.choice([c, c, '?', '*', '*' + c]) for c in text)
        else:
            p = ''.join(r.choice('ab*?') for _ in range(r.randint(1, 5)))
        return p + ' ' + text
    return lines(one() for _ in range(some(r, 6)))


@task
def files(r):
    names = ['a', 'b', 'a.b']
    def path():
        return r.choice(['', '', '/', '../']) + r.choice(names + ['a/b', 'b/a', 'a/a', 'a/..', '.', '..'])
    out = []
    for _ in range(some(r, 30)):
        c = r.choice(['mkdir'] * 5 + ['write'] * 3 + ['rm', 'mv', 'mv', 'cp', 'cp', 'undo', 'undo', 'cd', 'cd', 'pwd', 'cat',
                                                     'ls', 'ls', 'size', 'find'])
        out.append({'mkdir': f'mkdir {path()}', 'write': f'write {path()} {r.choice(["x", "two words"])}',
                    'mv': f'mv {path()} {path()}', 'cp': f'cp {path()} {path()}', 'undo': 'undo', 'pwd': 'pwd',
                    'find': f'find {r.choice(names)}'}.get(c) or f'{c} {path()}')
    return lines(out + r.choice([[], ['ls /', 'size /', 'find a']]))


@task
def sheet(r):
    def cell():
        return r.choice('AB') + str(r.randint(1, 4))
    def formula(depth):
        k = r.randint(0, 9)
        if depth == 0 or k < 4:
            return r.choice([cell(), cell(), str(r.randint(0, 9))])
        if k < 6:
            a, b = sorted([r.randint(1, 4), r.randint(1, 4)])
            c, d = sorted([r.choice('AB'), r.choice('AB')])
            return f'{r.choice(["SUM", "COUNT", "MAX"])}({c}{a}:{d}{b})'
        if k == 6:
            return '-' + formula(0)
        if k == 7:
            return f'({formula(depth - 1)})'
        return f'{formula(depth - 1)}{r.choice(["+", "-", "*", "/", " + "])}{formula(depth - 1)}'
    out = []
    for _ in range(some(r, 24)):
        out.append(r.choice([f'set {cell()} {r.choice([r.randint(-20, 20), r.randint(0, 9), "a b"])}',
                             f'set {cell()} ={formula(2)}', f'set {cell()} ={formula(2)}', f'clear {cell()}',
                             f'insert {r.randint(1, 4)}', f'delete {r.randint(1, 4)}', f'get {cell()}', f'get {cell()}',
                             f'get {cell()}', f'show {cell()}']))
    return lines(out)


@task
def script(r):
    """Loops count down a variable that nothing else changes, so every program ends. A list can come to contain itself,
    which the task does not allow. `mistakes.py` leaves out such programs, since the stored solution cannot print them."""
    numbers, others, loops = ['a', 'b'], ['l', 't'], [0]
    def e(depth):
        k = r.randint(0, 13)
        if depth == 0 or k < 5:
            return r.choice([str(r.randint(0, 5)), r.choice(numbers), r.choice(numbers), r.choice(others), 'true', '"x"',
                             str(r.randint(0, 5))])
        x, y = e(depth - 1), e(depth - 1)
        if k < 8:
            return f'{x} {r.choice("+-*/%")} {y}'
        if k == 8:
            return f'({x} {r.choice(["+", "-", "=="])} {y})'
        if k == 9:
            return f'{r.choice("lt")}[{x}]'
        if k == 10:
            return f'[{x}, {y}]'
        if k == 11:
            return r.choice([f'len({r.choice(others)})', f'push(l, {x})', 'pop(l)', f'str({x})', f'-{r.choice(numbers)}'])
        return f'{r.choice(["f", "f", "g"])}({x})' if k == 12 else c(depth - 1)
    def c(depth):
        k = r.randint(0, 5)
        if depth == 0 or k < 3:
            return f'{r.choice(numbers)} {r.choice(["<", "<=", ">", ">=", "==", "!="])} {r.choice(numbers + ["2"])}'
        return f'!({c(depth - 1)})' if k == 3 else f'{c(depth - 1)} {r.choice(["&&", "||"])} {c(depth - 1)}'
    def s(depth):
        k = r.randint(0, 11 if depth else 7)
        if k < 4:
            return f'print {e(2)};'
        if k < 8:
            return r.choice([f'let {r.choice("ab")} = {e(1)};', f'{r.choice("ab")} = {e(2)};', f'l[{e(0)}] = {e(1)};',
                             f'push(l, {e(1)});'])
        inner = ' '.join(s(depth - 1) for _ in range(r.randint(1, 3)))
        if k < 10:
            return f'if {c(1)} {{ {inner} }}' + (f' else {{ {s(depth - 1)} }}' if r.random() < .5 else '')
        loops[0] += 1
        i = 'k' + 'abcdefghijklmnopqrstuvwxyz'[loops[0] % 26] + 'x' * (loops[0] // 26)
        return f'let {i} = {r.randint(1, 3)}; while {i} > 0 {{ {inner} {i} = {i} - 1; }}'
    out = [f'let a = {r.randint(0, 5)}; let b = {r.randint(0, 3)}; let l = [1, 2]; let t = "xy";',
           f'fn f(a) {{ {r.choice(["b = b + 1;", "let b = 7;", "push(l, a);", ""])} {r.choice(["return a + 1;", "return a;", ""])} }}']
    return lines(x.replace('  ', ' ') for x in out + [s(2) for _ in range(r.randint(1, 8))])


if __name__ == '__main__':
    import sys
    for seed in range(3):
        print(ALL[sys.argv[1]](random.Random(seed)), end='---\n')
