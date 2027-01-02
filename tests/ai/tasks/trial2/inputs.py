"""The inputs of the second trial: three examples, then ten hidden ones. `agree.py` works out the answers."""
import random

r = random.Random(77)


def lines(*items):
    return ''.join(i + '\n' for i in items)


# Names have only letters, so that nothing here breaks the grammar.
script = ['''fn add(list, x) {
    push(list, x);   # changes the list of the caller
}
let a = [1, "two"];
let b = a;
add(b, [true]);
print a;
print len(a) + a[0] * -7 / 2;
if a == b && a != [1, "two", [true]] { print "same"; } else { print "other"; }
''', '''let n = 3;
while n > 0 { let sq = n * n; print str(n) + ":" + str(sq); n = n - 1; }
print sq;
print "never";
''', '''print [1, 2][2 - 1];
print 1 < 2 || missing;
print 1 + true;
''', '', '''let x = 1;
fn f() { x = x + 1; let x = 10; x = x + 1; return x; }
print f(); print x;
if true { let x = 5; x = 6; { } }
'''.replace('{ } ', '') + '''if x == 2 { x = 7; let x = x + 1; print x; } print x;
fn g(a) { let y = a; }
print g(4); print y;
''', '''fn fib(n) { if n < 2 { return n; } return fib(n - 1) + fib(n - 2); }
print fib(18);
fn deep(n) { if n == 0 { return []; } return [deep(n - 1)]; }
print deep(5);
fn down(n) { if n > 0 { return down(n - 1); } }
print down(450);
fn even(n) { if n == 0 { return true; } return odd(n - 1); }
fn odd(n) { if n == 0 { return false; } return even(n - 1); }
print even(301);
''', '''fn say(t, v) { print t; return v; }
print say("a", false) && say("b", true);
print say("c", true) || say("d", 1);
let l = [0, 0];
l[say("i", 1)] = say("v", 5);
print l;
print say("l", 1) - say("r", 2) * say("s", 3);
print !(1 == "1") && ![] == [];
''', '''print -7 / 2; print -7 % 2; print 7 % -2; print 7 / -2; print - -3; print 2 - 3 - 4; print 100 / 7 / 2;
print 1 + 2 * 3 == 7; print "abc" < "abd"; print "Z" < "a"; print "" < "a"; print "hello"[4]; print 0 * -1;
print (1 + 2) * 3; print !true == false; print 1 < 2 == true; print len("") ; print 9007199254740991;
print 5 % 0;
''', '''let rows = [];
let i = 0;
while i < 3 { let row = []; let j = 0; while j < 3 { push(row, i * j); j = j + 1; } push(rows, row); i = i + 1; }
print rows;
let first = rows[0];
rows[0][1] = "x";
first[2] = rows[1];
rows[1][0] = false;
print rows;
print first[2][0];
print pop(rows[2]) + pop(rows[2]);
print rows[2];
print push(rows, 1);
let s = "ab"; s[0] = "c";
''', '''let list = [5, 3, 9, -1, 7, 3];
fn sort(a) {
  let i = 0;
  while i < len(a) {
    let j = len(a) - 1;
    while j > i { if a[j - 1] > a[j] { let t = a[j]; a[j] = a[j - 1]; a[j - 1] = t; } j = j - 1; }
    i = i + 1;
  }
  return a;
}
print sort(list) == list;
print list;
let none = [];
print pop(none);
''', '''let len = 4;
print len([len, len]);
fn f(a, b) { while true { a = a + 1; if a > b { return [a, b]; } } }
print f(1, 5)[0];
let p = [1]; let q = [p, p]; q[0][0] = 2; print q; print q[0] == q[1]; print [1] == [1];
print str(str(1)) + str([str(1)]) + str(true);
print f(1);
''', '''# sieve
let n = 30000; let s = []; let i = 0;
while i < n { push(s, true); i = i + 1; }
i = 2; let count = 0;
while i < n { if s[i] { count = count + 1; let j = i * i; while j < n { s[j] = false; j = j + i; } } i = i + 1; }
print count;
let t = ""; i = 0; while i < 20 { t = t + str(i % 10); i = i + 1; } print t;
print nothing(boom);
''', '''fn f(a) { let a = a + 1; return a; }
print f(1);
let x = [1, 2, 3]; let k = 0;
fn next() { k = k + 1; return k; }
x[next()] = x[next()]; print x; print k;
let y = 1; while y < 3 { let z = [y]; push(z, z[0]); print z; y = y + 1; }
if [1] { print 1; }
''']
assert len(script) == 13

COLS = 'ABCD'


def formula(rows, depth):
    k = r.randint(0, 9)
    cell = lambda: f'{r.choice(COLS)}{r.randint(1, rows)}'
    if depth == 0 or k < 3:
        return r.choice([cell(), cell(), cell(), str(r.randint(0, 9))])
    if k < 5:
        a, b = sorted(r.sample(range(1, rows + 1), 2)) if r.random() < .7 else [r.randint(1, rows)] * 2
        c, d = sorted([r.choice(COLS), r.choice(COLS)])
        return f'{r.choice(["SUM", "COUNT", "MAX"])}({c}{a}:{d}{b})'
    if k == 5:
        return '-' + formula(rows, 0)
    if k == 6:
        return f'({formula(rows, depth - 1)})'
    return f'{formula(rows, depth - 1)}{r.choice(["+", "-", "*", "/", " + "])}{formula(rows, depth - 1)}'


def sheet_of(count, rows, filled=0.35):
    out = []
    for _ in range(count):
        c = f'{r.choice(COLS)}{r.randint(1, rows)}'
        k = r.random()
        if k < filled * .5: out.append(f'set {c} {r.choice([str(r.randint(-50, 50)), str(r.randint(0, 9)), "a b"])}')
        elif k < filled: out.append(f'set {c} ={formula(rows, 2)}')
        elif k < filled + .03: out.append(f'clear {c}')
        elif k < filled + .08: out.append(f'insert {r.randint(1, rows)}')
        elif k < filled + .13: out.append(f'delete {r.randint(1, rows)}')
        elif k < .8: out.append(f'get {c}')
        else: out.append(f'show {c}')
    return lines(*out)


sheet = [lines('set A1 5', 'set A2 =A1 * (2+1)', 'set B1 =SUM(A1:A2)/0', 'get A2', 'get B1', 'insert 2', 'show B1', 'show A3', 'get C9', 'set A1 hi there', 'get A3', 'get A1'),
         lines('set A1 =B1', 'set B1 =A1+1', 'set C1 =COUNT(A1:B1)', 'get C1', 'set B1 007', 'show B1', 'get C1', 'get A1'),
         lines('set A1 =A3+SUM(A3:A5)+SUM(A2:A3)', 'delete 3', 'show A1', 'get A1', 'delete 2', 'show A1'), '',
         lines('set A1 =-2*-3', 'get A1', 'set A2 =-7/2', 'get A2', 'set A3 =2-3-4', 'get A3', 'set A4 =- - 5', 'show A4', 'get A4', 'set A5 =0*-1', 'get A5', 'set A6 =8/2/2*3', 'get A6'),
         lines('set A1 x', 'set A2 =A1+B9/0', 'get A2', 'set A3 =1/0+A1', 'get A3', 'set A4 =A3', 'get A4', 'set A5 =A9/A8', 'get A5', 'set A6 =A1', 'get A6'),
         lines('set A1 =A1', 'set B1 =1/0+A1', 'get B1', 'set B2 =SUM(A1:A3)', 'get B2', 'set A1 4', 'get B2', 'set A3 =B2', 'get B2', 'get A3', 'clear A3', 'get B2', 'get A3'),
         lines('set B5 =MAX(A1:A3)', 'get B5', 'set A2 -4', 'get B5', 'set A1 text', 'get B5', 'set A3 =A2/0', 'get B5', 'set C1 =COUNT(A1:B5)', 'get C1', 'delete 3', 'get C1', 'show B4'),
         lines('set A5 1', 'set B1 =A5', 'set B2 =SUM(A4:A6)', 'delete 4', 'show B1', 'show B2', 'delete 5', 'show B2', 'delete 4', 'show B2', 'show B1', 'get B2', 'insert 1', 'show B3', 'set Z999 3', 'get Z999', 'set A1 =Z999', 'get A1'),
         lines('set A1 -0', 'show A1', 'get A1', 'set A2 1 2', 'get A2', 'set A3 1.5', 'set A4 =SUM(A1:A3)', 'get A4', 'set A5 -', 'show A5', 'set A6 =0012+A1', 'show A6'.replace('A6', 'A4')),
         sheet_of(500, 5), sheet_of(500, 8, 0.45), lines(*(f'set A{i} =A{i - 1}+A{i - 1}-A{i - 1}' if i > 1 else 'set A1 1' for i in range(1, 300)), 'get A299', 'set A1 =A299', 'get A150')]

NAMES = ['a', 'b', 'c', 'a.b']


def files_of(count):
    """Keeps a rough list of paths that were used, so that most commands find something."""
    known = ['/']
    out = []

    def new():
        return r.choice(known).rstrip('/') + '/' + r.choice(NAMES)

    def some():
        p = r.choice(known)
        return r.choice([p, p, p, p, r.choice(NAMES), '..', '.', '../' + r.choice(NAMES), './' + r.choice(NAMES), new()])
    for i in range(count):
        c = r.choice(['mkdir'] * 6 + ['write'] * 3 + ['rm', 'mv', 'mv', 'mv', 'cp', 'undo', 'undo', 'cd', 'cd', 'pwd', 'cat', 'ls', 'ls', 'size', 'find'])
        if c in ('mkdir', 'write'):
            p = new() if r.random() < .8 else some()
            known = (known + [p])[-12:] if p[0] == '/' else known
            out.append(f'mkdir {p}' if c == 'mkdir' else f'write {p} {r.choice(["x", "two words", "hello"])}')
        elif c in ('mv', 'cp'):
            p = new() if r.random() < .5 else some()
            known = (known + [p])[-12:] if p[0] == '/' else known
            out.append(f'{c} {some()} {p}')
        elif c in ('undo', 'pwd'): out.append(c)
        elif c == 'find': out.append(f'find {r.choice(NAMES)}')
        else: out.append(f'{c} {some()}')
        if i % 40 == 39: known = ['/'] + known[-3:]
    return lines(*out, 'ls /', 'size /', *(f'find {n}' for n in NAMES))


files = [lines('mkdir docs', 'write docs/a.txt hello there', 'cp docs docs', 'ls docs', 'size /', 'find a.txt', 'cd docs/docs', 'undo', 'pwd', 'rm ..', 'cd ..', 'undo', 'ls .'),
         lines('mkdir a', 'mkdir b', 'mv a b', 'ls b', 'mv b/a c', 'ls /', 'undo', 'undo', 'undo', 'ls /', 'undo', 'undo', 'ls /'),
         lines('ls /', 'mkdir x/y', 'mkdir x', 'write x text', 'cat x', 'nothing/../x'.replace('nothing', 'cd nothing'), 'find zzz'), '',
         lines('mkdir a', 'mkdir a/b', 'mv a a/b', 'mv a a', 'mv a a/c', 'cp a a/b/c', 'find a', 'find b', 'find c', 'ls a/b/c/b', 'cp a a/b/c', 'find c'),
         lines('write f 1', 'write f 22', 'write g 333', 'mv f g', 'cp f f', 'cat f', 'undo', 'undo', 'cat f', 'size /', 'undo', 'ls /', 'cat g'),
         lines('mkdir a', 'cd a', 'write x hi', 'cp . b', 'cp . /b', 'mv . /c', 'ls /', 'cd ..', 'cd b', 'cp .. z', 'mv ../a ..', 'mv ../a d', 'ls', 'pwd').replace('ls\n', 'ls .\n'),
         lines('mkdir a', 'mkdir a/b', 'cd a/b', 'undo', 'cd /', 'undo', 'undo', 'undo', 'mkdir /', 'rm /', 'cp / a', 'mkdir ..', 'write . x', 'write .. x', 'ls /'),
         lines('mkdir b', 'write b.x 1', 'mkdir b.y', 'mkdir b0', 'write b/q 5', 'mkdir b.y/q', 'mkdir b0/q', 'ls /', 'find q', 'ls b/q', 'cat b', 'ls b.y/q', 'ls b/q/..', 'cat b/./q'),
         lines('mkdir a', 'mkdir a/b', 'write a/b/f x', 'mv a/b/f /g', 'cd a/b', 'mv /g .', 'ls .', 'mv ../../a/b/f ../h', 'ls ..', 'rm ../../a', 'rm ../b', 'undo', 'undo', 'ls .', 'undo', 'ls .', 'undo', 'undo', 'pwd'),
         files_of(1000), files_of(1000), files_of(150)]
