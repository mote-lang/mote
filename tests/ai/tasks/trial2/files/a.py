import sys, copy
# a folder is a dict and a file is a str; folders are never changed in place, so that old trees stay whole
root = {}
cwd = ()
old = []
class Bad(Exception): pass
def get(path, r=None):
    n = root if r is None else r
    for x in path:
        if type(n) is not dict or x not in n: raise Bad
        n = n[x]
    return n
def walk(p):
    """the place of a path, where the last part may not exist: (tuple, is the last part a name)"""
    at = () if p[0] == '/' else cwd
    parts = [x for x in p.split('/') if x]
    plain = False
    for i, x in enumerate(parts):
        if type(get(at)) is not dict: raise Bad
        plain = False
        if x == '.': continue
        if x == '..': at = at[:-1]; continue
        at = at + (x,); plain = True
    return at, plain
def exists(path):
    try: get(path); return True
    except Bad: return False
def put(n, path, v):
    """a new tree where v is at path; None removes"""
    m = dict(n)
    if len(path) == 1:
        if v is None: del m[path[0]]
        else: m[path[0]] = v
    else: m[path[0]] = put(n[path[0]], path[1:], v)
    return m
def size(n): return len(n) if type(n) is str else sum(map(size, n.values()))
def every(n, at=''):
    for k, v in n.items():
        yield at + '/' + k, k
        if type(v) is dict: yield from every(v, at + '/' + k)
def do(line):
    global root, cwd
    w = line.split(' ', 2); c = w[0]
    new = None
    if c == 'undo':
        if not old: raise Bad
        if type(get(cwd, old[-1])) is not dict: raise Bad
        root = old.pop(); return
    if c == 'pwd': print('/' + '/'.join(cwd)); return
    if c == 'find':
        r = sorted(p for p, k in every(root) if k == w[1])
        print('\n'.join(r) if r else '(none)'); return
    at, plain = walk(w[1])
    if c == 'mkdir':
        if exists(at) or not plain: raise Bad
        new = put(root, at, {})
    elif c == 'write':
        if not plain or exists(at) and type(get(at)) is dict: raise Bad
        new = put(root, at, w[2])
    elif c == 'rm':
        get(at)
        if cwd[:len(at)] == at: raise Bad
        new = put(root, at, None)
    elif c in ('mv', 'cp'):
        v = get(at)
        if not at: raise Bad
        to, pl = walk(w[2])
        if exists(to) and type(get(to)) is dict: to = to + (at[-1],)
        elif not pl: raise Bad
        if exists(to): raise Bad
        t = root
        if c == 'mv':
            if cwd[:len(at)] == at or to[:len(at)] == at: raise Bad
            t = put(t, at, None)
        new = put(t, to, v)
    else:
        n = get(at)
        if c == 'cd':
            if type(n) is not dict: raise Bad
            cwd = at
        elif c == 'cat':
            if type(n) is dict: raise Bad
            print(n)
        elif c == 'size': print(size(n))
        elif type(n) is str: print(at[-1])
        else: print('\n'.join(k + '/' * (type(n[k]) is dict) for k in sorted(n)) if n else '(empty)')
        return
    old.append(root); root = new
for line in sys.stdin.read().split('\n'):
    if line:
        try: do(line)
        except Bad: print('error')
