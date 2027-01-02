import sys, re
sys.setrecursionlimit(100000)
cells = {}
def name(t): return (ord(t[0]) - 65, int(t[1:]))
def parts(t): return re.findall(r'#REF|[A-Z][0-9]+:[A-Z][0-9]+|[A-Z]+[0-9]+|[A-Z]+|[0-9]+|[-+*/()=]', t.replace(' ', ''))
RANGE = re.compile(r'([A-Z])([0-9]+):([A-Z])([0-9]+)$'); CELL = re.compile(r'([A-Z])([0-9]+)$')
def span(t):
    a, b, c, d = RANGE.match(t).groups()
    return [(x, y) for y in range(int(b), int(d) + 1) for x in range(ord(a) - 65, ord(c) - 64)]
def move(t, f, n):
    m = RANGE.match(t)
    if m:
        a, b, c, d = m.groups(); b, d = int(b), int(d)
        if f == 1: b += b >= n; d += d >= n
        elif b == d == n: return '#REF'
        else: b -= b > n; d -= d >= n
        return f'{a}{b}:{c}{d}'
    m = CELL.match(t)
    if m:
        a, b = m[1], int(m[2])
        if f == 1: b += b >= n
        elif b == n: return '#REF'
        else: b -= b > n
        return f'{a}{b}'
    return t
def deps(c):
    v = cells.get(c)
    if type(v) is not list: return []
    r = []
    for t in v:
        if RANGE.match(t): r += [x for x in span(t) if x in cells]
        elif CELL.match(t): r.append(name(t))
    return r
class Bad(Exception): pass
def values():
    color = {}; cyc = {}
    # a cell is bad if it can reach a cycle: remove cells without open dependencies again and again
    d = {c: set(x for x in deps(c) if type(cells.get(x)) is list) for c in cells if type(cells[c]) is list}
    order = []; changed = True
    while changed:
        changed = False
        for c in list(d):
            if all(x not in d for x in d[c]): order.append(c); del d[c]; changed = True
    val = {c: v for c, v in cells.items() if type(v) is not list}
    for c in d: val[c] = ('#CYCLE',)
    for c in order:
        try: val[c] = calc(cells[c], val)
        except Bad as e: val[c] = (e.args[0],)
    return val
def calc(T, val):
    p = 1
    def rd(c):
        v = val.get(c)
        if type(v) is tuple: raise Bad(v[0])
        return v
    def atom():
        nonlocal p
        t = T[p]; p += 1
        if t == '-': return -atom()
        if t == '(': v = add(); p += 1; return v
        if t == '#REF': raise Bad(t)
        if t.isdigit(): return int(t)
        if CELL.match(t):
            v = rd(name(t))
            if type(v) is str: raise Bad('#TEXT')
            return v or 0
        a = T[p + 1]; p += 3
        if a == '#REF': raise Bad(a)
        n = [v for v in map(rd, span(a)) if type(v) is int]
        return {'SUM': sum(n), 'COUNT': len(n), 'MAX': max(n, default=0)}[t]
    def mul():
        nonlocal p
        v = atom()
        while p < len(T) and T[p] in '*/':
            o = T[p]; p += 1; w = atom()
            if o == '*': v *= w
            else:
                if w == 0: raise Bad('#DIV')
                q = abs(v) // abs(w); v = q if (v < 0) == (w < 0) else -q
        return v
    def add():
        nonlocal p
        v = mul()
        while p < len(T) and T[p] in '+-':
            o = T[p]; p += 1; w = mul(); v = v + w if o == '+' else v - w
        return v
    return add()
for line in sys.stdin.read().split('\n'):
    if not line: continue
    w = line.split(' ', 2)
    if w[0] == 'set':
        t = w[2]
        cells[name(w[1])] = int(t) if re.fullmatch('-?[0-9]+', t) else parts(t) if t[0] == '=' else t
    elif w[0] == 'clear': cells.pop(name(w[1]), None)
    elif w[0] in ('insert', 'delete'):
        n = int(w[1]); f = 1 if w[0] == 'insert' else -1
        new = {}
        for (x, y), v in cells.items():
            if f == -1 and y == n: continue
            if type(v) is list: v = [move(t, f, n) for t in v]
            new[(x, y + f if y >= n else y)] = v
        cells = new
    elif w[0] == 'get':
        v = values().get(name(w[1]), '')
        print(v[0] if type(v) is tuple else v)
    else:
        v = cells.get(name(w[1]), '')
        print(''.join(v) if type(v) is list else v)
