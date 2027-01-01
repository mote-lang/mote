import sys
waiting = {}
for time, line in enumerate(sys.stdin.read().splitlines()):
    w = line.split()
    if w[0] == 'next':
        if waiting:
            name = min(waiting, key=lambda n: (-waiting[n][0], waiting[n][1]))
            del waiting[name]
            print(name)
        else:
            print('nobody')
    elif (w[1] in waiting) == (w[0] == 'add'):
        print('refused')
    elif w[0] == 'add':
        waiting[w[1]] = (int(w[2]), time)
    elif w[0] == 'change':
        waiting[w[1]] = (int(w[2]), waiting[w[1]][1])
    else:
        del waiting[w[1]]
print('waiting', len(waiting))
