import sys, re
rows = [[c.strip(' ') for c in l.split('|')] for l in sys.stdin.read().split('\n') if l != '']
n = len(rows[0])
rows = [r + [''] * (n - len(r)) for r in rows]
cols = list(zip(*rows))
w = [max(map(len, c)) for c in cols]
num = [any(c[1:]) and all(re.fullmatch('-?[0-9]+', x) for x in c[1:] if x) for c in cols]
def line(r): print('  '.join(x.rjust(k) if u else x.ljust(k) for x, k, u in zip(r, w, num)).rstrip(' '))
line(rows[0]); print('  '.join('-' * k for k in w))
for r in rows[1:]: line(r)
for c, u in zip(cols, num):
    if u: print(f'{c[0]}: {sum(int(x) for x in c[1:] if x)}')
