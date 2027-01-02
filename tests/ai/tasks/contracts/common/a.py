import sys
rows = [list(map(int, l.split())) for l in sys.stdin.read().splitlines()]
a, b = rows[0][1:], rows[1][1:]
n, m = len(a), len(b)
best = [[0] * (m + 1) for _ in range(n + 1)]
for i in range(n - 1, -1, -1):
    for j in range(m - 1, -1, -1):
        best[i][j] = best[i + 1][j + 1] + 1 if a[i] == b[j] else max(best[i + 1][j], best[i][j + 1])
out, i, j = [], 0, 0
while best[i][j]:
    k = j
    while k < m and b[k] != a[i]:
        k += 1
    if k < m and best[i + 1][k + 1] + 1 == best[i][j]:
        out.append(a[i])
        j = k + 1
    i += 1
print(len(out))
print(*out) if out else print('empty')
