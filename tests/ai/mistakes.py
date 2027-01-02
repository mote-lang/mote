#!/usr/bin/env python3
"""python3 tests/ai/mistakes.py [TASK ...]: makes the inputs and the wrong programs for the test of contracts, and saves them in
tasks/wrong/TASK.json. Each wrong program is a correct Python program of an AI with one detail changed. Programs of the AIs
that are wrong themselves go to `real`."""
import ast, concurrent.futures, copy, glob, json, os, random, sys
from common import EXAMPLES, HERE, judge, read, same
from generate import ALL
from shapes import GROUP, answered

WANTED = 5
LONGEST = 100000  # only so much of each output is kept and compared, as in MANY
POOL = 300  # random inputs that decide whether a program is wrong, besides the ten hidden tests

# Runs inside the container: one Python program on many inputs, each in a process of its own.
MANY = '''
import json, os, signal, sys
job = json.load(sys.stdin)
code = compile(job['program'], 'main.py', 'exec')
out = []
for text in job['inputs']:
    with open('/tmp/in', 'w') as f:
        f.write(text)
    child = os.fork()
    if child == 0:
        os.dup2(os.open('/tmp/in', os.O_RDONLY), 0)
        os.dup2(os.open('/tmp/out', os.O_WRONLY | os.O_CREAT | os.O_TRUNC), 1)
        os.dup2(os.open('/dev/null', os.O_WRONLY), 2)
        sys.stdin, sys.stdout = open(0), open(1, 'w')
        signal.alarm(2)
        status = 1
        try:
            exec(code, {'__name__': '__main__'})
            status = 0
        except SystemExit as e:
            status = 0 if e.code in (None, 0) else 1
        except BaseException:
            pass
        try:
            sys.stdout.flush()
        except BaseException:
            status = 1
        os._exit(status)
    _, status = os.waitpid(child, 0)
    with open('/tmp/out', errors='replace') as f:
        out.append(f.read(100000) if status == 0 else None)
    if status != 0 and job['strict']:
        break
print(json.dumps(out))
'''


def outputs_of(pairs, strict=False):
    """What each Python program prints for each of its inputs, or None where it fails. `pairs` has programs with their
    inputs. If strict, a program is given up at its first failure. One container does several programs."""
    parts = [(k, program, inputs[i:i + 100]) for k, (program, inputs) in enumerate(pairs) for i in range(0, len(inputs), 100)]
    out = [[] for _ in pairs]
    for i in range(0, len(parts), 36):
        some = parts[i:i + 36]
        jobs = [json.dumps({'program': p, 'inputs': inputs, 'strict': strict}) for _, p, inputs in some]
        for (k, _, inputs), r in zip(some, judge('python', MANY, jobs)['runs']):
            out[k] += json.loads(r['out']) if r['code'] == 0 else [None] * len(inputs)
    return out


def outputs(program, inputs):
    return outputs_of([(program, inputs)])[0]


SWAP = {ast.Lt: ast.LtE, ast.LtE: ast.Lt, ast.Gt: ast.GtE, ast.GtE: ast.Gt, ast.Eq: ast.NotEq, ast.NotEq: ast.Eq,
        ast.Add: ast.Sub, ast.Sub: ast.Add, ast.And: ast.Or, ast.Or: ast.And, ast.In: ast.NotIn, ast.NotIn: ast.In,
        ast.Mult: ast.Add, ast.FloorDiv: ast.Mult}
LINES = (ast.Assign, ast.AugAssign, ast.Expr, ast.Break, ast.Continue, ast.If, ast.Return)


def change(source, n, way):
    """Changes one detail at the node with the number n. Returns what was done and the program, or None."""
    tree = ast.parse(source)
    node = list(ast.walk(tree))[n]
    what = None
    if isinstance(node, ast.Compare) and way < len(node.ops) and type(node.ops[way]) in SWAP:
        old = node.ops[way]
        node.ops[way] = SWAP[type(old)]()
        what = f'{type(old).__name__} to {type(node.ops[way]).__name__}'
    elif isinstance(node, (ast.BinOp, ast.BoolOp, ast.AugAssign)) and way == 0 and type(node.op) in SWAP:
        old = node.op
        node.op = SWAP[type(old)]()
        what = f'{type(old).__name__} to {type(node.op).__name__}'
    elif isinstance(node, ast.Constant) and type(node.value) is int:
        node.value += 1 - 2 * way
        what = f'{node.value - 1 + 2 * way} to {node.value}'
    elif isinstance(node, ast.Constant) and type(node.value) is bool and way == 0:
        node.value = not node.value
        what = f'{not node.value} to {node.value}'
    elif isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.Not) and way == 0:
        node.op = ast.UAdd()
        what = 'not taken out'
    elif isinstance(node, LINES) and way == 1:
        for parent in ast.walk(tree):
            for field in ('body', 'orelse'):
                block = getattr(parent, field, None)
                if isinstance(block, list) and any(x is node for x in block):
                    at = next(i for i, x in enumerate(block) if x is node)
                    block[at] = ast.copy_location(ast.Pass(), node)
                    what = f'{type(node).__name__} taken out'
    return what and (f'line {node.lineno}: {what}', ast.unparse(tree))


def inputs_for(task, seed, count, known=()):
    r, out = random.Random(f'{task} {seed}'), []
    while len(out) < count:
        text = ALL[task](r)
        if text not in out and text not in known:
            out.append(text)
    return out


def programs(task):
    """All accepted programs of the AIs for a task."""
    for path in sorted(glob.glob(os.path.join(HERE, 'results', GROUP[task], f'*.{task}.*.json'))):
        record = json.load(open(path))
        if record['accepted']:
            yield os.path.basename(path)[:-5], record['language'], record['attempts'][-1]['program']


def right_answers(task, inputs):
    got = outputs(read('tasks', GROUP[task], task, 'a.py'), inputs)
    assert task == 'script' or None not in got, task
    return [(i, o) for i, o in zip(inputs, got) if o is not None]


def make(task):
    tests = json.loads(read('tasks', GROUP[task], task, 'tests.json'))
    trying = right_answers(task, inputs_for(task, 'try', 105))[:100]
    pool = [(t['input'], t['output'][:LONGEST]) for t in tests]
    used = {i for i, _ in trying + pool}
    pool += right_answers(task, inputs_for(task, 'choose', POOL + 20, used))[:POOL]
    texts = [i for i, _ in pool]
    good, real = [], []
    for name, language, program in programs(task):
        if language == 'python':
            got = outputs(program, texts)
        else:
            got = []
            for i in range(0, len(texts), 60):
                got += [r['out'][:LONGEST] if r['code'] == 0 else None for r in judge(language, program, texts[i:i + 60])['runs']]
        wrong = [i for i, (g, (_, a)) in enumerate(zip(got, pool)) if g is not None and not same(g, a)]
        stopped = got.count(None)
        if wrong or stopped:
            real.append({'name': name, 'language': language, 'wrong': len(wrong), 'stopped': stopped, 'example': wrong and {
                'input': texts[wrong[0]], 'right': pool[wrong[0]][1], 'got': got[wrong[0]]}, 'program': program})
        elif language == 'python':
            good.append((name, program))
    tried = [(name, source, n, way) for name, source in good for n in range(len(list(ast.walk(ast.parse(source)))))
             for way in range(2)]
    random.Random(f'{task} order').shuffle(tried)
    wrong, seen, count, at = [], set(), 0, 0
    while len(wrong) < WANTED and at < len(tried):
        some = []  # the next changes, which are judged together but taken in their order
        while len(some) < 36 and at < len(tried):
            name, source, n, way = tried[at]
            at += 1
            changed = change(source, n, way)
            if changed:
                some.append((name, *changed))
        count += len(some)
        for size in (EXAMPLES, 43):  # most fail early
            got = outputs_of([(program, texts[:size]) for _, _, program in some], True)
            some = [s for s, g in zip(some, got)
                    if None not in g and all(same(x, a) for x, (_, a) in zip(g[:EXAMPLES], pool))]
        for i in range(0, len(some), 9):
            if len(wrong) == WANTED:
                break
            for (name, what, program), got in zip(some[i:], outputs_of([(p, texts) for _, _, p in some[i:i + 9]], True)):
                failed = sum(g is None or not same(g, a) for g, (_, a) in zip(got, pool))
                if None in got or not failed or tuple(got) in seen or len(wrong) == WANTED:
                    continue
                try:
                    for g in got:
                        answered(task, g)
                except ValueError:
                    continue  # the parameters of `solve` could not even hold this answer
                seen.add(tuple(got))
                wrong.append({'source': name, 'change': what, 'wrong': failed, 'program': program})
    with open(os.path.join(HERE, 'tasks', 'wrong', task + '.json'), 'w', encoding='utf-8') as f:
        json.dump({'inputs': [{'input': i, 'output': o} for i, o in trying], 'wrong': wrong, 'real': real}, f, indent=1,
                  ensure_ascii=False)
        f.write('\n')
    return (f'{task}: {len(good)} correct Python programs, {count} changes tried, wrong on '
            f'{[w["wrong"] for w in wrong]} of {len(pool)}; real: {[(r["name"], r["wrong"], r["stopped"]) for r in real]}')


if __name__ == '__main__':
    os.makedirs(os.path.join(HERE, 'tasks', 'wrong'), exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(3) as workers:
        for line in workers.map(make, sys.argv[1:] or sorted(GROUP)):
            print(line, flush=True)
