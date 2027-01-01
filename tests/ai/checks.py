#!/usr/bin/env python3
"""python3 tests/ai/checks.py [--repeats 1] [--spend 20] [--only TEXT] [--fake]: lets every AI model write ten tests and a
contract for each of the 20 tasks, from the task alone. The options and limits are those of perform.py."""
import json, os, re
from common import HERE, judge, read
from perform import ATTEMPTS, EFFORT, MODELS, Claude, options_of, program_in, question, run_all
from shapes import GROUP, SHAPES, assemble

AIM = '''The programs of other people for this task have mistakes in them. What you write is used to find the wrong \
programs. It should reject as many wrong programs as possible, and it must never reject a program that is right. You \
do not see any of the programs.
'''
TESTS = '''You write tests for a program. You get the description of its task, with three examples.

''' + AIM + '''
Write exactly ten tests. Each is a complete input that the task allows, and the exact output that a right program \
prints for it. Do not repeat the three examples.

Answer with a single code block that contains a JSON array of ten objects, each with the texts "input" and "output". \
You cannot run anything.
'''
CONTRACT = '''You write a contract in Mote, a new language that you have not seen before. Its complete reference is below. \
You get the description of a task for a program, with three examples.

''' + AIM + '''
The contract belongs to a function `solve`, which does the work of the program on values instead of text. The contract \
is checked with the parameters and the result of `solve`, for the answers of many programs and for many small inputs that the \
task allows. A `requires` or `ensures` that does not hold, or that stops, rejects the program. Checking one answer may take \
at most 10 seconds.

Answer with a single code block that contains only:
- the structs, if any are given, exactly as they are given
- any functions that your contract needs
- the function `solve`, with its first line exactly as given, then your `requires` and `ensures` lines, and then the \
body `{ ... }`, literally with the three dots, on a line of its own. You do not write the body

Write no `main`. Names that start with `wire` are not allowed. You cannot run anything. If it does not compile, you see the \
errors, and answer again with everything complete.
'''


def tests_in(text):
    """The tests in an answer, or a string that says what is wrong with them."""
    try:
        tests = json.loads(text)
    except ValueError as e:
        return f'This is not valid JSON: {e}'
    if not isinstance(tests, list) or len(tests) != 10:
        return 'This is not an array of ten tests.'
    if not all(isinstance(t, dict) and isinstance(t.get('input'), str) and isinstance(t.get('output'), str) for t in tests):
        return 'Each test must be an object with the texts "input" and "output".'
    return tests


def check_of(task, kind, block):
    """Returns what is saved of a good answer, and the complaint about a bad one."""
    if kind == 'tests':
        found = tests_in(block)
        return (None, found) if isinstance(found, str) else (found, '')
    program = assemble(task, block)
    if program is None:
        return None, 'The first line of `solve` is not exactly as given, or its body is not `{ ... }`.'
    built = judge('mote', program, [])
    if not built['built']:
        return None, 'It does not compile:\n```\n' + built['errors'][:6000] + '\n```'
    return program, ''


class Fake:
    def __init__(self, task, kind):
        structs, head, _ = SHAPES[task]
        good = json.dumps([{'input': 'x\n', 'output': 'y\n'}] * 10) if kind == 'tests' else (
            f'{structs}\n\n{head}\n    ensures 1 == 1\n{{ ... }}\n')
        self.answers = ['Hm.', '```\n[1]\n```', f'```\n{good}\n```']

    def ask(self, text):
        return self.answers.pop(0), {'models': ['fake'], 'cost': 0}

    def close(self):
        pass


def write(model, task, kind, repeat, options):
    say = question(GROUP[task], task, json.loads(read('tasks', GROUP[task], task, 'tests.json')))
    system = TESTS
    if kind == 'contract':
        structs, head, meaning = SHAPES[task]
        say += f'\n## The function\n\n```java\n{structs}{structs and chr(10) * 2}{head}\n```\n\n{meaning}\n'
        system = CONTRACT + '\n' + open(os.path.join(HERE, '../../docs/SYNTAX.md'), encoding='utf-8').read()
    talk = Fake(task, kind) if options.fake else Claude(model, system, options)
    record = {'model': model, 'effort': EFFORT, 'task': task, 'kind': kind, 'repeat': repeat, 'check': None, 'attempts': []}
    try:
        for _ in range(ATTEMPTS):
            answer, used = talk.ask(say)
            block = program_in(answer)
            attempt = {'answer': block, 'errors': 'There is no code block in your answer.', 'used': used}
            record['attempts'].append(attempt)
            if block is not None:
                record['check'], attempt['errors'] = check_of(task, kind, block)
                if record['check'] is not None:
                    break
            say = attempt['errors'] + '\nAnswer again with everything complete, in a single code block.'
    finally:
        talk.close()
    return record


if __name__ == '__main__':
    options = options_of([])
    jobs = [(m, t, k, n) for n in range(1, options.repeats + 1) for m in reversed(MODELS) for t in sorted(GROUP)
            for k in ('tests', 'contract')]

    def do(*job):
        record = write(*job, options)
        return record, 'written' if record['check'] is not None else 'not written'
    run_all(os.path.join(HERE, 'results', 'checks'), jobs, do, options)
