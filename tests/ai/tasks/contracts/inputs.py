"""The inputs of the 9 tasks that were added for the test of contracts: three examples, then ten hidden ones."""
import os, random, sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
from generate import ALL, lines

r = random.Random(20270101)


def more(name, *given):
    """Fills up to 13 different inputs with random ones."""
    out = list(given)
    while len(out) < 13:
        text = ALL[name](r)
        if text not in out and len(text) > 30:
            out.append(text)
    return out


def row(count, low, high):
    return ' '.join(map(str, [count] + [r.randint(low, high) for _ in range(count)]))


common = more('common', lines(['5 1 2 3 2 1', '4 2 1 3 1']), lines(['3 1 2 3', '3 3 2 1']), lines(['2 5 6', '1 7']),
              '0\n0\n', lines(['0', '2 1 1']), lines([row(200, 0, 5), row(200, 0, 5)]), lines([row(200, -1000, 1000)] * 2),
              lines([row(200, 0, 60), row(150, 0, 60)]), lines(['4 1 1 1 1', '2 1 1']))

full = '534678912672195348198342567859761423426853791713924856961537284287419635345286179'


def board(text):
    return lines(text[i:i + 9] for i in range(0, 81, 9))


sudoku = more('sudoku', board('53..7....6..195....98....6.8...6...34..8.3..17...2...6.6....28....419..5....8..79'),
              board(full[:40] + '.' + full[41:]), board('55' + '.' * 79), board(full), board(full[:80] + '8'),
              board('..............3.85..1.2.......5.7.....4...1...9.......5......73..2.1........4...9'),
              board('12345678.........9' + '.' * 63))

weight = more('weight', lines(['10 4', '5 10', '4 40', '6 30', '3 50']), lines(['3 2', '4 100', '5 1']), lines(['7 1', '7 9']),
              '0 0\n', lines(['0 3', '0 5', '1 9', '0 6']), lines(['1000 50'] + [f'{r.randint(1, 99)} {r.randint(1, 10**6)}' for _ in range(50)]),
              lines(['1000 50'] + [f'{r.randint(50, 150)} {r.randint(900000, 10**6)}' for _ in range(50)]),
              lines(['5 3', '1000 1000000', '5 1', '1 1']))

queue = more('queue', lines(['add ann 3', 'add bob 5', 'add cy 5', 'next', 'change ann 5', 'next', 'next', 'next']),
             lines(['add a 1', 'add a 2', 'leave b', 'change b 1', 'leave a', 'add b -4']), lines(['next', 'add z 0']), '',
             lines(['add a 1', 'add b 1', 'leave a', 'add a 1', 'next']), lines(['add a 1', 'add b 2', 'change b 1', 'next']),
             lines(r.choice([f'add {a}{b} {r.randint(-9, 9)}', f'change {a}{b} {r.randint(-9, 9)}', 'next', f'leave {a}{b}'])
                   for _ in range(100) for a in 'abcd' for b in 'wxyz')[:16000])

names = [a + b for a in 'abcdefghij' for b in 'qrstuvwxyz']
jobs = more('jobs', lines(['wash cook eat shop', 'cook eat', 'shop cook', 'eat wash']), lines(['c b a']), lines(['a b c d', 'b c', 'c b', 'c d']),
            lines(['a', 'a a']), lines(['b a', 'b a', 'b a']), lines([' '.join(r.sample(names, 100))] + [
                ' '.join(sorted(r.sample(names, 2), reverse=True)) for _ in range(150)]),
            lines([' '.join(names)] + [' '.join(r.sample(names, 2)) for _ in range(90)]))

records = more('records', lines(['-points +name', 'bob 30 5', 'al 25 7', 'cy 41 5', 'al 60 5']), lines(['+age -points', 'z 20 0', 'y 20 0', 'x 9 -5']),
               '+name +age\n', lines(['-age -name', 'a 5 1']), lines(['+age +points', *['b 5 1', 'a 5 1', 'c 5 1', 'a 5 1']]),
               lines(['-name +points'] + [f'{r.choice("abc")}{r.choice("abc")} {r.randint(0, 120)} {r.randint(-20, 20)}' for _ in range(1000)]))

orders = more('orders', lines(['3', '7 ann', '2 bob', '5 al', '2 100', '9 50', '7 30', '7 70', '9 1']), lines(['1', '4 zoe']), lines(['0', '3 10']), '0\n',
              lines(['3', '30 al', '4 al', '200 al', '200 5', '4 5']), lines(['100'] + [
                  f'{i * 7 + 1} {r.choice("abcdef")}{r.choice("xyz")}' for i in r.sample(range(1000), 100)] + [
                  f'{r.randrange(1000) * 7 + 1} {r.randint(1, 10**6)}' for _ in range(1000)]))

stock = more('stock', lines(['deliver pen 10', 'sell pen 4', 'sell ink 1', 'return pen 5', 'return pen 3', 'deliver cup 2']), lines(['sell a 1', 'return a 1']),
             lines(['deliver b 5', 'sell b 5', 'deliver a 1', 'return b 6']), '', lines(['deliver a 1', 'return a 1', 'sell a 2', 'sell a 1', 'return a 1', 'return a 1']),
             lines(f'{r.choice(["deliver", "sell", "sell", "return"])} {r.choice(names[:12])} {r.randint(1, 10**6)}' for _ in range(1000)))

wrap = more('wrap', '10\nThe quick brown fox  jumps\nover it.\n\n\nEnd\n', '4\nabcdefghij k lm\n', '7\n\n  \n', '5\n', '1\na bc d\n', '3\nabcdef g\n\nabcdefg h\n',
            '100\n' + lines(' '.join('x' * r.randint(1, 30) for _ in range(r.randint(0, 12))) for _ in range(60)), '5\n  a b c d  \n e\n   \n\n f')
