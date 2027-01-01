#!/usr/bin/env python3
"""python3 tests/bench/bench.py (or `make bench`): measures Mote, Rust, Go and C in a container, and prints tables for
docs/MEASUREMENTS.md: the size of each program, the time and memory to compile it, and the time and memory to run it.

Each language has its usual settings. Rust, Go and C also have the smallest file that needs nothing else on the system.
Times are the middle one of several. All files are in memory, so the disk plays no part."""
import os, random, re, statistics, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
WORK = '/tmp/bench'
COMPILES, RUNS = 7, 7
PROGRAMS = ['hello', 'primes', 'words', 'trees', 'large']
SMALL = ['-C', 'opt-level=z', '-C', 'lto', '-C', 'codegen-units=1', '-C', 'panic=abort', '-C', 'strip=symbols']
WAYS = [  # name, end of the file, command
    ('Mote', 'mt', ['/mote/bin/mote', 'build', 'IN', '-o', 'OUT']),
    ('C', 'c', ['gcc', '-O2', 'IN', '-o', 'OUT']),
    ('C, small', 'c', ['musl-gcc', '-Os', '-s', '-static', 'IN', '-o', 'OUT']),
    ('Rust', 'rs', ['rustc', '--edition', '2021', '-O', 'IN', '-o', 'OUT']),
    ('Rust, small', 'rs', ['rustc', '--edition', '2021', *SMALL, '--target', 'x86_64-unknown-linux-musl', 'IN', '-o', 'OUT']),
    ('Go', 'go', ['go', 'build', '-o', 'OUT', 'IN']),
    ('Go, small', 'go', ['go', 'build', '-ldflags=-s -w', '-o', 'OUT', 'IN']),
]


def large(end, count=1000):
    """The same program of 1,000 short functions in each language, to see how compiling grows."""
    head = {'mt': '', 'c': '#include <stdio.h>\n#include <stdint.h>\n\n', 'rs': '', 'go': 'package main\n\nimport "fmt"\n\n'}[end]
    first = {'mt': 'int f{0}(int a, int b) {{', 'c': 'int32_t f{0}(int32_t a, int32_t b) {{',
             'rs': 'fn f{0}(a: i32, b: i32) -> i32 {{', 'go': 'func f{0}(a int32, b int32) int32 {{'}[end]
    variable = {'mt': 'mut int', 'c': 'int32_t', 'rs': 'let mut', 'go': 'var'}[end]
    kind = ' int32' if end == 'go' else ''
    semi = '' if end == 'go' else ';'
    loop = {'mt': 'for (int i = 0; i < {1}; i++) {{', 'c': 'for (int32_t i = 0; i < {1}; i++) {{', 'rs': 'for i in 0..{1} {{',
            'go': 'for i := int32(0); i < {1}; i++ {{'}[end]
    test = 'if (sum > {2}) {{' if end in ('mt', 'c') else 'if sum > {2} {{'
    shape = '\n'.join([first, f'    {variable} sum{kind} = a{semi}', '    ' + loop, f'        sum += b % 7 + i * {{3}}{semi}',
                       '        ' + test, f'            sum -= {{2}}{semi}', '        }}', '    }}', f'    return sum{semi}', '}}', '', ''])
    text = head + ''.join(shape.format(i, i % 9 + 2, i % 500 + 50, i % 5 + 1) for i in range(count))
    text += {'mt': 'void main() {\n    mut int x = 1;\n', 'c': 'int main(void) {\n    int32_t x = 1;\n',
             'rs': 'fn main() {\n    let mut x: i32 = 1;\n', 'go': 'func main() {\n\tvar x int32 = 1\n'}[end]
    text += ''.join(f'    x = f{i}(x, {i}){semi}\n' for i in range(count))
    return text + {'mt': '    print(x);\n}\n', 'c': '    printf("%d\\n", x);\n}\n', 'rs': '    println!("{x}");\n}\n',
                   'go': '    fmt.Println(x)\n}\n'}[end]


def source(program, end):
    if program == 'large':
        return large(end)
    with open(os.path.join(HERE, 'programs', f'{program}.{end}')) as f:
        return f.read()


def words():
    """About 6 MB of text with 50,000 different words, some much more frequent than others."""
    r = random.Random('words')
    known = {}
    while len(known) < 50000:
        known[''.join(r.choice('abcdefghijklmnopqrstuvwxyz') for _ in range(r.randint(2, 10)))] = True
    known = list(known)
    return '\n'.join(' '.join(known[int(50000 * r.random() ** 3)] for _ in range(12)) for _ in range(75000)) + '\n'


def measure(kind, command, text=''):
    """Returns milliseconds, KB and the output."""
    env = dict(os.environ, MOTE_SECONDS='60', MOTE_MEGABYTES='4000')
    with open(WORK + '/in', 'w') as f:
        f.write(text)
    with open(WORK + '/in') as f:
        r = subprocess.run(['/measure', WORK + '/result', kind, *command], stdin=f, capture_output=True, text=True, env=env)
    if r.returncode != 0:
        sys.exit(f'{command} ended with {r.returncode}:\n{(r.stdout + r.stderr)[:3000]}')
    ns, kb = open(WORK + '/result').read().split()
    return int(ns) / 1e6, int(kb), r.stdout


def table(title, results, show):
    print(f'\n**{title}**\n\n| | ' + ' | '.join(PROGRAMS) + ' |\n|---' + '|---' * len(PROGRAMS) + '|')
    for name, _, _ in WAYS:
        print(f'| {name} | ' + ' | '.join(show(results[name, p]) for p in PROGRAMS) + ' |')


def number(x):
    return f'{x:,.0f}' if x >= 10 else f'{x:.1f}'


def inside():
    os.makedirs(WORK, exist_ok=True)
    for command in (['gcc', '--version'], ['rustc', '--version'], ['go', 'version'], ['/mote/bin/mote', 'version']):
        print('- ' + subprocess.run(command, capture_output=True, text=True).stdout.split('\n')[0])
    text, results, answers = words(), {}, {}
    # The languages take turns, so that a busy moment of the computer does not hit only one of them.
    for program in PROGRAMS:
        made = {name: [] for name, _, _ in WAYS}
        for n in range(-1, COMPILES):
            for name, end, command in WAYS:
                # Go keeps what it has compiled, so each time the source is a little different. The round -1 does not count.
                path = f'{WORK}/{program}.{end}'
                with open(path, 'w') as f:
                    f.write(source(program, end) + f'// {name} {n}\n')
                out = f'{WORK}/{program}-{name.replace(", ", "-")}'
                ms, kb, _ = measure('time', [{'IN': path, 'OUT': out}.get(c, c) for c in command])
                if n >= 0:
                    made[name].append((ms, kb))
        ran = {name: [] for name, _, _ in WAYS}
        for n in range(RUNS):
            for name, _, _ in WAYS:
                out = f'{WORK}/{program}-{name.replace(", ", "-")}'
                ms, _, answer = measure('time', [out], text if program == 'words' else '')
                if answers.setdefault(program, answer) != answer:
                    sys.exit(f'{program} in {name} prints something else:\n{answer[:500]}\ninstead of\n{answers[program][:500]}')
                ran[name].append(ms)
        for name, _, _ in WAYS:
            out = f'{WORK}/{program}-{name.replace(", ", "-")}'
            with open(out, 'rb') as f:
                alone = b'/ld-linux' not in f.read(4096)
            results[name, program] = {
                'size': os.path.getsize(out), 'alone': alone, 'compile': statistics.median(m for m, _ in made[name]),
                'compile memory': max(k for _, k in made[name]), 'run': statistics.median(ran[name]), 'spread': (min(ran[name]), max(ran[name])),
                'memory': measure('memory', [out], text if program == 'words' else '')[1]}
        print(f'<!-- {program} done -->', file=sys.stderr, flush=True)
    table('Size of the program, in KB (* needs the C library of the system)', results,
          lambda r: number(r['size'] / 1024) + ('' if r['alone'] else '*'))
    table('Most memory while running, in KB', results, lambda r: number(r['memory']))
    table('Time to compile, in milliseconds', results, lambda r: number(r['compile']))
    table('Most memory of one process while compiling, in MB', results, lambda r: number(r['compile memory'] / 1024))
    table('Time to run, in milliseconds', results, lambda r: number(r['run']))


if __name__ == '__main__':
    if '--inside' in sys.argv:
        inside()
    else:
        root = os.path.dirname(os.path.dirname(HERE))
        subprocess.run(['docker', 'build', '-q', '-t', 'mote-bench', '-f', HERE + '/Dockerfile', root], check=True, stdout=subprocess.DEVNULL)
        sys.exit(subprocess.run(['docker', 'run', '--rm', '--network', 'none', '--tmpfs', '/tmp:exec,size=2g', '--cap-add', 'SYS_PTRACE',
                                 'mote-bench']).returncode)
