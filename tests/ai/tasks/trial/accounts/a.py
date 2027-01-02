import sys
acc = {}
for n, line in enumerate(sys.stdin.read().splitlines(), 1):
    w = line.split()
    ok = True
    if w[0] == 'open':
        ok = w[1] not in acc
        if ok: acc[w[1]] = int(w[2])
    elif w[0] == 'deposit':
        ok = w[1] in acc
        if ok: acc[w[1]] += int(w[2])
    elif w[0] == 'transfer':
        ok = w[1] in acc and w[2] in acc and acc[w[1]] >= int(w[3])
        if ok: acc[w[1]] -= int(w[3]); acc[w[2]] += int(w[3])
    else:
        ok = w[1] in acc and w[2] in acc and w[1] != w[2]
        if ok: acc[w[2]] += acc.pop(w[1])
    if not ok: print(f'line {n} refused')
for k in sorted(acc): print(k, acc[k])
print('total', sum(acc.values()))
