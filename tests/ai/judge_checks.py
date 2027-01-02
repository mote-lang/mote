#!/usr/bin/env python3
"""python3 tests/ai/judge_checks.py [TEXT]: tries the saved tests and contracts on the wrong programs of their task, as docs/STEP0.md
says, saves the result in results/judged, and shows the tables. Files that exist are not made again."""
import collections, concurrent.futures, glob, json, os, sys
from common import HERE, judge, read, same
from mistakes import outputs, outputs_of
from perform import MODELS
from shapes import GROUP, given, job

WAYS = ['own tests', 'contract, same inputs', 'contract, random inputs', 'second program, random inputs']
RESULTS = os.path.join(HERE, 'results')


def load(*path):
    with open(os.path.join(*path), encoding='utf-8') as f:
        return json.load(f)


def holds(program, task, pairs):
    """Whether the contract accepts each pair of input and answer."""
    out, slow = {}, 0
    todo = list(dict.fromkeys(pairs))
    jobs = []
    for text, answer in todo:
        try:
            jobs.append(job(task, text, answer))
        except ValueError:
            jobs.append(None)  # `solve` could not return this, so it is rejected
    for i in range(0, len(todo), 25):
        some = [(p, j) for p, j in zip(todo[i:i + 25], jobs[i:i + 25])]
        real = [j for _, j in some if j is not None]
        runs = iter(judge('mote', program, real)['runs'] if slow < 25 and real else [])
        for p, j in some:
            r = next(runs, {'code': None, 'err': 'too slow'}) if j is not None else {'code': 1, 'err': 'not in the form of an answer'}
            slow += r['code'] is None
            out[p] = (r['code'] == 0, r['err'][:600])
    return out


def measure(inputs, right, wrong, accepts):
    """`accepts(i, answer)` is the verdict of a check. An answer of None means that the program stopped."""
    rejected = [i for i in range(len(inputs)) if not accepts(i, right[i])]
    good = [i for i in range(len(inputs)) if i not in set(rejected)]
    return {'caught': [any(w[i] is None or not same(w[i], right[i]) and not accepts(i, w[i]) for i in good) for w in wrong],
            'rejects_right': [inputs[i] for i in rejected], 'inputs': len(inputs)}


def decide(model, task, repeat):
    made = load(HERE, 'tasks', 'wrong', task + '.json')
    tests = load(RESULTS, 'checks', f'{model}.{task}.tests.{repeat}.json')['check'] or []
    contract = load(RESULTS, 'checks', f'{model}.{task}.contract.{repeat}.json')['check']
    suspects = [w['program'] for w in made['wrong']]
    allowed = []
    for t in tests:
        try:
            given(task, t['input'])
            allowed.append(t)
        except (ValueError, IndexError):
            pass  # an input that the task does not allow shows nothing
    own = [(t, o) for t, o in zip(allowed, outputs(read('tasks', GROUP[task], task, 'a.py'), [t['input'] for t in allowed])) if o is not None]
    texts, right = [t['input'] for t, _ in own], [o for _, o in own]
    wrong = outputs_of([(p, texts) for p in suspects]) if texts else [[] for _ in suspects]
    many, answers = [t['input'] for t in made['inputs']], [t['output'] for t in made['inputs']]
    wrong_many = outputs_of([(p, many) for p in suspects])
    result = {'model': model, 'task': task, 'repeat': repeat, 'not allowed': len(tests) - len(own),
              'detectable': [any(g is None or not same(g, a) for g, a in zip(w, answers)) for w in wrong_many], 'ways': {}}
    result['ways'][WAYS[0]] = measure(texts, right, wrong, lambda i, a: same(a, own[i][0]['output']))
    empty = {'caught': [False] * len(suspects), 'rejects_right': [], 'inputs': 0}
    for way, ins, rs, ws in ((WAYS[1], texts, right, wrong), (WAYS[2], many, answers, wrong_many)):
        if contract is None:
            result['ways'][way] = empty
            continue
        known = holds(contract, task, list(zip(ins, rs)) + [(i, a) for w in ws for i, a, r in zip(ins, w, rs)
                                                            if a is not None and not same(a, r)])
        result['ways'][way] = measure(ins, rs, ws, lambda i, a: known[ins[i], a][0])
        result['ways'][way]['why'] = [known[i, r][1] for i, r in zip(ins, rs) if not known[i, r][0]][:3]
    second = load(RESULTS, GROUP[task], f'{model}.{task}.python.1.json')
    if second['accepted']:
        other = outputs(second['attempts'][-1]['program'], many)
        result['ways'][WAYS[3]] = measure(many, answers, wrong_many, lambda i, a: other[i] is not None and same(other[i], a))
    else:
        result['ways'][WAYS[3]] = empty
    if contract is not None:  # the examples of the task would have shown some contracts that are too strict
        shown = load(HERE, 'tasks', GROUP[task], task, 'tests.json')[:3]
        result['rejects_example'] = not all(ok for ok, _ in holds(contract, task, [(t['input'], t['output']) for t in shown]).values())
    return result


def percent(values):
    values = list(values)
    return f'{100 * sum(values) / len(values):.0f}%' if values else '-'


def show():
    runs = [load(f) for f in sorted(glob.glob(os.path.join(RESULTS, 'judged', '*.json')))]
    for model in MODELS:
        rs = [r for r in runs if r['model'] == model]
        if not rs:
            continue
        print(f'\n{model}: {len(rs)} checks of each kind. {percent(d for r in rs for d in r["detectable"])} of the wrong programs '
              f'are wrong on one of the random inputs. {sum(r["not allowed"] for r in rs)} own tests were not allowed by the task')
        print(f'{"":32}{"caught":>8}{"rejects correct":>17}')
        for way in WAYS:
            print(f'{way:32}{percent(c for r in rs for c in r["ways"][way]["caught"]):>8}'
                  f'{percent(bool(r["ways"][way]["rejects_right"]) for r in rs):>17}')
        lead = collections.Counter()
        for r in rs:
            lead[r['task']] += sum(r['ways'][WAYS[2]]['caught']) - sum(r['ways'][WAYS[0]]['caught'])
        best = [t for t, _ in lead.most_common(3)]
        for way in (WAYS[0], WAYS[2]):
            print(f'without {", ".join(best)}: {way} {percent(c for r in rs if r["task"] not in best for c in r["ways"][way]["caught"])}')
        print('contracts that reject a visible example:', [r['task'] for r in rs if r.get('rejects_example')])
        print('contracts that reject a right answer:', [(r['task'], len(r['ways'][WAYS[2]]['rejects_right'])) for r in rs if r['ways'][WAYS[2]]['rejects_right']])
        print('tests that reject a right answer:', [(r['task'], len(r['ways'][WAYS[0]]['rejects_right'])) for r in rs if r['ways'][WAYS[0]]['rejects_right']])
        for kind in ('tests', 'contract'):
            made = [load(f) for f in glob.glob(os.path.join(RESULTS, 'checks', f'{model}.*.{kind}.*.json'))]
            used = [a['used'] for m in made for a in m['attempts']]
            print(f'{kind}: {sum(m["check"] is not None for m in made)} of {len(made)} written, '
                  f'{sum(len(m["attempts"]) == 1 for m in made)} at the first attempt, {sum(u["output"] for u in used) // len(made)} tokens each, ${sum(u["cost"] for u in used):.2f}')
    print('\ncaught of 5, by task:', ', '.join(WAYS))
    for task in sorted(GROUP):
        print(f'{task:12}' + '   '.join(f'{m.split("-")[1]:>6} ' + ' '.join(str(sum(r['ways'][w]['caught'])) for w in WAYS)
                                        for m in MODELS for r in runs if (r['model'], r['task']) == (m, task)))


if __name__ == '__main__':
    os.makedirs(os.path.join(RESULTS, 'judged'), exist_ok=True)
    jobs = []
    for f in sorted(glob.glob(os.path.join(RESULTS, 'checks', '*.contract.*.json'))):
        model, task, _, repeat, _ = os.path.basename(f).split('.')
        path = os.path.join(RESULTS, 'judged', f'{model}.{task}.{repeat}.json')
        if not os.path.exists(path) and os.path.exists(f.replace('.contract.', '.tests.')) and ''.join(sys.argv[1:]) in path:
            jobs.append((path, model, task, repeat))

    def one(path, *what):
        made = decide(*what)
        with open(path, 'w', encoding='utf-8') as f:
            json.dump(made, f, indent=1, ensure_ascii=False)
            f.write('\n')
        print('judged', *what, flush=True)
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        for j in [pool.submit(one, *j) for j in jobs]:
            j.result()
    show()
