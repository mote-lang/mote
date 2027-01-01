import sys
g = [list(l) for l in sys.stdin.read().split()]
full = (1 << 9) - 1
rows, cols, boxes = [0] * 9, [0] * 9, [0] * 9
ok, free = True, []
for y in range(9):
    for x in range(9):
        if g[y][x] == '.':
            free.append((y, x))
            continue
        b = 1 << int(g[y][x]) - 1
        k = y // 3 * 3 + x // 3
        if (rows[y] | cols[x] | boxes[k]) & b:
            ok = False
        rows[y] |= b; cols[x] |= b; boxes[k] |= b


def solve():
    if not free:
        return True
    left = lambda p: full & ~(rows[p[0]] | cols[p[1]] | boxes[p[0] // 3 * 3 + p[1] // 3])
    at = min(range(len(free)), key=lambda i: bin(left(free[i])).count('1'))
    y, x = p = free.pop(at)
    k, can = y // 3 * 3 + x // 3, left(p)
    for d in range(9):
        b = 1 << d
        if can & b:
            rows[y] |= b; cols[x] |= b; boxes[k] |= b
            g[y][x] = str(d + 1)
            if solve():
                return True
            rows[y] ^= b; cols[x] ^= b; boxes[k] ^= b
    free.insert(at, p)
    return False


print('\n'.join(map(''.join, g)) if ok and solve() else 'none')
