import heapq, sys
lines = sys.stdin.read().splitlines()
names = lines[0].split()
after, count = {n: [] for n in names}, dict.fromkeys(names, 0)
for l in lines[1:]:
    a, b = l.split()
    after[a].append(b)
    count[b] += 1
ready = [n for n in names if count[n] == 0]
heapq.heapify(ready)
order = []
while ready:
    n = heapq.heappop(ready)
    order.append(n)
    for b in after[n]:
        count[b] -= 1
        if count[b] == 0:
            heapq.heappush(ready, b)
print(' '.join(['order:'] + order))
never = sorted(set(names) - set(order))
if never:
    print(' '.join(['never:'] + never))
