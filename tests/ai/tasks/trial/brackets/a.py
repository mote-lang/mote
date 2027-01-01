import sys
L = sys.stdin.read().split('\n')
pair = {'(': ')', '[': ']', '{': '}'}
def look(s):
    st = []
    for i, c in enumerate(s, 1):
        if c in pair: st.append(pair[c])
        elif c in ')]}' and (not st or st.pop() != c): return f'wrong at {i}'
    return 'missing ' + ''.join(reversed(st)) if st else 'ok'
for s in L[1:1 + int(L[0])]: print(look(s))
