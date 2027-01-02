import sys, re
s = sys.stdin.read()
class Bad(Exception): pass
toks = []
i = 0
R = re.compile(r'[{}\[\],:]|"[ !#-\[\]-~]*"|true|false|null|(?:0|-?[1-9][0-9]{0,14})(?![0-9])')
W = re.compile(r'[ \n]*')
try:
    while True:
        i = W.match(s, i).end()
        if i == len(s): break
        m = R.match(s, i)
        if not m: raise Bad
        # words and numbers must not touch each other
        if toks and toks[-1][1] == i and toks[-1][0][-1].isalnum() and m.group()[0] in '-0123456789tfn': raise Bad
        i = m.end(); toks.append((m.group(), i))
    T = [t for t, _ in toks] + ['$']
    p = 0
    def value(ind):
        global p
        t = T[p]; p += 1
        if t in '{[' :
            close = '}' if t == '{' else ']'
            if T[p] == close: p += 1; return t + close
            out = []
            while True:
                k = ''
                if t == '{':
                    k = T[p]
                    if k[0] != '"' or T[p+1] != ':': raise Bad
                    p += 2; k += ': '
                out.append(ind + '  ' + k + value(ind + '  '))
                p += 1
                if T[p-1] == close: return t + '\n' + ',\n'.join(out) + '\n' + ind + close
                if T[p-1] != ',': raise Bad
        if t in '}],:$': raise Bad
        return t
    r = value('')
    if T[p] != '$': raise Bad
    print(r)
except Bad:
    print('invalid')
