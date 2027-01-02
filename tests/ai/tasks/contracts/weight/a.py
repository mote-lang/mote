import sys
v = list(map(int, sys.stdin.read().split()))
best = [0] * (v[0] + 1)
for i in range(v[1]):
    w, x = v[2 + 2 * i], v[3 + 2 * i]
    for c in range(v[0], w - 1, -1):
        best[c] = max(best[c], best[c - w] + x)
print(best[v[0]])
