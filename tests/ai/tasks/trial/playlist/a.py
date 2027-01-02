import sys
L = sys.stdin.read().splitlines()
a = list(map(int, L[0].split()))[1:]
old = []
for line in L[1:]:
    c, *v = line.split(); v = list(map(int, v)); n = len(a); b = None
    if c == 'undo':
        if old: a = old.pop()
        else: print('invalid'); continue
    else:
        if c == 'insert' and 1 <= v[0] <= n + 1: b = a[:v[0]-1] + [v[1]] + a[v[0]-1:]
        if c == 'remove' and 1 <= v[0] <= n: b = a[:v[0]-1] + a[v[0]:]
        if c == 'move' and 1 <= v[0] <= n and 1 <= v[1] <= n: b = a[:]; b.insert(v[1]-1, b.pop(v[0]-1))
        if c == 'reverse' and 1 <= v[0] <= v[1] <= n: b = a[:v[0]-1] + a[v[0]-1:v[1]][::-1] + a[v[1]:]
        if b is None: print('invalid'); continue
        old.append(a); a = b
    print(*a) if a else print('empty')
