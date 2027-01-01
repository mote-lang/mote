import sys
lines = sys.stdin.read().splitlines()
rules = [(r[0], ['name', 'age', 'points'].index(r[1:])) for r in lines[0].split()]
people = [(n, int(a), int(p)) for n, a, p in (l.split() for l in lines[1:])]
for sign, k in reversed(rules):
    people.sort(key=lambda p: p[k], reverse=sign == '-')
for p in people:
    print(*p)
print('first:', ' '.join(p[0] for p in people if all(p[k] == people[0][k] for _, k in rules)) or 'none')
