import sys
T = [(1000,'M'),(900,'CM'),(500,'D'),(400,'CD'),(100,'C'),(90,'XC'),(50,'L'),(40,'XL'),(10,'X'),(9,'IX'),(5,'V'),(4,'IV'),(1,'I')]
def roman(n):
    s = ''
    for v, r in T:
        while n >= v: s += r; n -= v
    return s
words = {roman(n): n for n in range(1, 4000)}
total = 0
for w in sys.stdin.read().split():
    if w in words: print(words[w]); total += words[w]
    elif w.lstrip('-').isdigit() and 1 <= int(w) <= 3999: print(roman(int(w))); total += int(w)
    else: print('bad')
print('sum', total)
