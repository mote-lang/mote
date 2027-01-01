import sys
lines = [l.split() for l in sys.stdin.read().splitlines()]
n = int(lines[0][0])
names = {int(a): b for a, b in lines[1:n + 1]}
got = {k: [] for k in names}
unknown = []
for a, b in lines[n + 1:]:
    if int(a) in got:
        got[int(a)].append(int(b))
    elif a not in unknown:
        unknown.append(a)
for k in sorted(names, key=lambda k: (-sum(got[k]), names[k], k)):
    print(names[k], len(got[k]), sum(got[k]), max(got[k], default=0))
for u in unknown:
    print('unknown', u)
print('sum', sum(map(sum, got.values())))
