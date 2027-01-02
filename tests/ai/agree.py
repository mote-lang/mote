#!/usr/bin/env python3
"""python3 tests/ai/agree.py GROUP: runs both solutions of each task on all its inputs, and writes the answers to
tests.json if they agree. Inputs that must end with an error are listed in ERRORS in inputs.py. With --check, tests.json must already hold the same."""
import json, os, runpy, sys
from common import EXAMPLES, HERE, judge, read, same, tasks

group = sys.argv[1]
inputs = runpy.run_path(os.path.join(HERE, 'tasks', group, 'inputs.py'))
bad = 0
for task in tasks(group):
    given = inputs[task]
    assert len(given) == EXAMPLES + 10 and len(set(given)) == len(given), f'{task}: {len(given)} inputs, or repeated'
    a = judge('python', read('tasks', group, task, 'a.py'), given)
    b = judge('typescript', read('tasks', group, task, 'b.ts'), given)
    if not b['built']:
        print(task, b['errors']); bad += 1; continue
    tests = []
    for i, (x, y) in enumerate(zip(a['runs'], b['runs'])):
        if (x['code'] == 0) != (y['code'] == 0) or None in (x['code'], y['code']) or x['code'] == 0 and not same(x['out'], y['out']):
            print(f'{task}, input {i + 1}: the solutions differ\n{given[i][:300]}\n--- a\n{x["out"][:300]}{x["err"]}\n--- b\n{y["out"][:300]}{y["err"]}')
            bad += 1
        if x['code'] != 0 and given[i] not in inputs.get('ERRORS', []):  # a crash of both is not an agreement
            print(f'{task}, input {i + 1}: both solutions fail, and ERRORS does not list it\n{given[i][:300]}\n{x["err"]}')
            bad += 1
        tests.append({'input': given[i], 'output': x['out'] if x['code'] == 0 else None})
    path = os.path.join(HERE, 'tasks', group, task, 'tests.json')
    text = json.dumps(tests, indent=1) + '\n'
    if '--check' in sys.argv and open(path).read() != text:
        print(task, 'tests.json is different'); bad += 1
    elif '--check' not in sys.argv:
        open(path, 'w').write(text)
    print(task, 'agrees' if not bad else '')
sys.exit(bad > 0)
