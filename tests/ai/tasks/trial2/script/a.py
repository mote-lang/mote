import sys, re
sys.setrecursionlimit(100000)
import threading
threading.stack_size(256 * 1024 * 1024)
src = sys.stdin.read()
toks = [m for m in re.findall(r'#[^\n]*|"[^"]*"|[a-z]+|[0-9]+|\|\||&&|[=!<>]=|[^\s]', src) if m[0] != '#'] + ['$']
p = 0
def nxt():
    global p
    p += 1; return toks[p-1]
def eat(t):
    assert nxt() == t, (t, p)
LV = [['||'], ['&&'], ['==', '!='], ['<', '<=', '>', '>='], ['+', '-'], ['*', '/', '%']]
def args(end):
    r = []
    while toks[p] != end:
        r.append(ex())
        if toks[p] == ',': nxt()
    nxt(); return r
def ex(l=0):
    if l == 6: return un()
    a = ex(l + 1)
    while toks[p] in LV[l]: o = nxt(); a = ('bin', o, a, ex(l + 1))
    return a
def un():
    if toks[p] in ('!', '-'): o = nxt(); return ('un', o, un())
    t = nxt()
    if t == '(': a = ex(); eat(')')
    elif t == '[': a = ('list', args(']'))
    elif t[0] == '"': a = ('lit', t[1:-1])
    elif t.isdigit(): a = ('lit', int(t))
    elif t in ('true', 'false'): a = ('lit', t == 'true')
    elif toks[p] == '(': nxt(); a = ('call', t, args(')'))
    else: a = ('var', t)
    while toks[p] == '[': nxt(); a = ('ix', a, ex()); eat(']')
    return a
def block():
    eat('{'); r = []
    while toks[p] != '}': r.append(st())
    nxt(); return r
funs = {}
def st():
    t = toks[p]
    if t == 'let': nxt(); n = nxt(); eat('='); e = ex(); eat(';'); return ('let', n, e)
    if t in ('print', 'return'): nxt(); e = ex(); eat(';'); return (t, e)
    if t == 'while': nxt(); e = ex(); return ('while', e, block())
    if t == 'if':
        nxt(); e = ex(); a = block(); b = []
        if toks[p] == 'else': nxt(); b = block()
        return ('if', e, a, b)
    e = ex()
    if toks[p] == '=': nxt(); v = ex(); eat(';'); return ('set', e, v)
    eat(';'); return ('ex', e)
main = []
while toks[p] != '$':
    if toks[p] == 'fn':
        nxt(); n = nxt(); eat('('); ps = []
        while toks[p] != ')':
            ps.append(nxt())
            if toks[p] == ',': nxt()
        nxt(); funs[n] = (ps, block())
    else: main.append(st())
class Err(Exception): pass
class Ret(Exception): pass
glob = {}
out = []
def num(x): return type(x) is int
def boo(x):
    if type(x) is not bool: raise Err('type')
    return x
def show(v, q=False):
    if type(v) is bool: return 'true' if v else 'false'
    if type(v) is int: return str(v)
    if type(v) is str: return '"' + v + '"' if q else v
    return '[' + ', '.join(show(x, True) for x in v) + ']'
def find(env, n):
    for s in reversed(env):
        if n in s: return s
    raise Err('name')
def at(a, i):
    if type(a) not in (list, str) or not num(i): raise Err('type')
    if not 0 <= i < len(a): raise Err('index')
    return a[i]
def ev(e, env):
    k = e[0]
    if k == 'lit': return e[1]
    if k == 'var': return find(env, e[1])[e[1]]
    if k == 'list': return [ev(x, env) for x in e[1]]
    if k == 'ix': a = ev(e[1], env); return at(a, ev(e[2], env))
    if k == 'un':
        v = ev(e[2], env)
        if e[1] == '!': return not boo(v)
        if not num(v): raise Err('type')
        return -v
    if k == 'bin':
        o = e[1]; a = ev(e[2], env)
        if o == '&&': return boo(a) and boo(ev(e[3], env))
        if o == '||': return boo(a) or boo(ev(e[3], env))
        b = ev(e[3], env)
        if o in ('==', '!='):
            r = type(a) is type(b) and (a is b if type(a) is list else a == b)
            return r == (o == '==')
        both = num(a) and num(b); txt = type(a) is str and type(b) is str
        if not (both or txt and o in ('+', '<', '<=', '>', '>=')): raise Err('type')
        if o == '+': return a + b
        if o == '-': return a - b
        if o == '*': return a * b
        if o == '<': return a < b
        if o == '<=': return a <= b
        if o == '>': return a > b
        if o == '>=': return a >= b
        if b == 0: raise Err('zero')
        q = abs(a) // abs(b); q = -q if (a < 0) != (b < 0) else q
        return q if o == '/' else a - q * b
    n, xs = e[1], e[2]
    built = {'len': 1, 'push': 2, 'pop': 1, 'str': 1}
    if n not in built and n not in funs: raise Err('name')
    if len(xs) != (built[n] if n in built else len(funs[n][0])): raise Err('arguments')
    v = [ev(x, env) for x in xs]
    if n == 'str': return show(v[0])
    if n == 'len':
        if type(v[0]) not in (list, str): raise Err('type')
        return len(v[0])
    if n in built:
        if type(v[0]) is not list: raise Err('type')
        if n == 'push': v[0].append(v[1]); return len(v[0])
        if not v[0]: raise Err('index')
        return v[0].pop()
    try: run(funs[n][1], [glob, dict(zip(funs[n][0], v))])
    except Ret as r: return r.args[0]
    return 0
def run(b, env):
    for s in b:
        k = s[0]
        if k == 'let': v = ev(s[2], env); env[-1][s[1]] = v
        elif k == 'print': out.append(show(ev(s[1], env)))
        elif k == 'return': raise Ret(ev(s[1], env))
        elif k == 'ex': ev(s[1], env)
        elif k == 'if': run(s[2] if boo(ev(s[1], env)) else s[3], env + [{}])
        elif k == 'while':
            while boo(ev(s[1], env)): run(s[2], env + [{}])
        elif s[1][0] == 'var': v = ev(s[2], env); find(env, s[1][1])[s[1][1]] = v
        else:
            a = ev(s[1][1], env); i = ev(s[1][2], env); v = ev(s[2], env)
            if type(a) is not list: raise Err('type')
            at(a, i); a[i] = v
def go():
    try: run(main, [glob])
    except Err as e: out.append('error: ' + e.args[0])
    sys.stdout.write(''.join(x + '\n' for x in out))
t = threading.Thread(target=go); t.start(); t.join()
