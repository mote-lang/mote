import sys
lines = sys.stdin.read().split('\n')
width = int(lines[0])
paragraphs, now = [], []
for l in lines[1:] + ['']:
    if l.split():
        now += l.split()
    elif now:
        paragraphs.append(now)
        now = []
texts = []
for p in paragraphs:
    out = ['']
    for w in p:
        if out[-1] and len(out[-1]) + 1 + len(w) <= width:
            out[-1] += ' ' + w
            continue
        if out[-1]:
            out.append('')
        while len(w) > width:
            out[-1] = w[:width]
            w = w[width:]
            out.append('')
        out[-1] = w
    texts.append('\n'.join(out))
if texts:
    print('\n\n'.join(texts))
