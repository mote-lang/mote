import sys
stock, sold, refused = {}, {}, 0
for line in sys.stdin.read().splitlines():
    what, item, n = line.split()
    n = int(n)
    if what == 'deliver':
        stock[item] = stock.get(item, 0) + n
    elif what == 'sell' and stock.get(item, 0) >= n:
        stock[item] -= n
        sold[item] = sold.get(item, 0) + n
    elif what == 'return' and sold.get(item, 0) >= n:
        stock[item] += n
        sold[item] -= n
    else:
        refused += 1
for item in sorted(stock):
    print(item, stock[item], sold.get(item, 0))
print('refused', refused)
