import sys
def fits(p, t):
    row = [True] + [False] * len(t)
    for c in p:
        if c == '*':
            for j in range(1, len(t) + 1): row[j] = row[j] or row[j-1]
        else:
            row = [False] + [row[j] and c in ('?', t[j]) for j in range(len(t))]
    return row[-1]
m = 0
for line in sys.stdin.read().splitlines():
    r = fits(*line.split(' ')); m += r
    print('yes' if r else 'no')
print('matches', m)
