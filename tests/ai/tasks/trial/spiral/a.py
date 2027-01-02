import sys
t = sys.stdin.read().split()
r, c = int(t[0]), int(t[1])
g = [t[2 + i * c:2 + (i + 1) * c] for i in range(r)] if c else []
out = []
while g:
    out += g.pop(0)
    g = [list(x) for x in zip(*g)][::-1]
print(*out)
