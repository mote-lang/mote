#!/usr/bin/env python3
"""python3 tests/ai/perform.py GROUP [--repeats 1] [--spend 20] [--five-hours 0.8] [--week 0.8] [--only TEXT] [--fake]

Gives every task to every AI model in every language, and saves one file for each run in results/GROUP. A run that
is saved is not done again, so the program can be stopped and started at any time.

It uses the Claude subscription that `claude` is signed in with. It stops when the 5 hours or the week of the
subscription are used up to the given part, before any paid extra use, or when the runs together would have cost
--spend dollars at the prices of the API. --fake uses the stored solutions and no AI."""
import argparse, concurrent.futures, json, os, re, subprocess, sys, tempfile, threading
from common import EXAMPLES, HERE, LANGUAGES, judge, read, tasks, verdict

MODELS = ['claude-opus-5-5', 'claude-sonnet-5-5', 'claude-haiku-5-5']
EFFORT = 'medium'
ATTEMPTS = 5
ABOUT = {
    'mote': 'Mote, a new language that you have not seen before. Its complete reference is below',
    'rust': 'Rust (stable, 2021 edition), compiled with overflow checks. Only the standard library is available',
    'python': 'Python 3.11. Only the standard library is available',
    'typescript': 'TypeScript, checked with `tsc --strict` and run with Node 24. Only the modules of Node are available',
}
SYSTEM = '''You write a program in {about}.

The program reads its input from standard input and prints its answer to standard output. It must be correct for every \
input that the task allows, not only for the examples. It may run for at most 10 seconds.

Answer with the complete program, in one file, as a single code block. You cannot run it yourself. It is compiled and \
tried on the examples. If something is wrong, you see it, and answer again with the complete corrected program.
'''

stop = threading.Event()
lock = threading.Lock()
state = {'spent': 0.0, 'why': ''}


def halt(why):
    with lock:
        state['why'] = state['why'] or why
    stop.set()


class Failed(Exception):
    """The AI could not be asked. The run is not saved."""


class Claude:
    """One conversation, without tools, settings or any knowledge of this project."""

    def __init__(self, model, system, options):
        self.options = options
        self.folder = tempfile.TemporaryDirectory()
        env = {k: v for k, v in os.environ.items() if not k.startswith(('CLAUDE', 'ANTHROPIC'))}
        self.process = subprocess.Popen(
            ['claude', '-p', '--safe-mode', '--tools', '', '--strict-mcp-config', '--model', model, '--effort', EFFORT,
             '--system-prompt', system, '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose',
             '--no-session-persistence'], cwd=self.folder.name, env=env, stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.cost = 0.0

    def ask(self, text):
        self.process.stdin.write(json.dumps({'type': 'user', 'message': {'role': 'user', 'content': text}}) + '\n')
        self.process.stdin.flush()
        for line in self.process.stdout:
            event = json.loads(line)
            if event['type'] == 'rate_limit_event':
                info = event['rate_limit_info']
                windows = info.get('unifiedWindows', {})
                for name, most in (('five_hour', self.options.five_hours), ('seven_day', self.options.week)):
                    used = windows.get(name, {}).get('utilization', 0)
                    state[name] = used
                    if used >= most:
                        halt(f'{used:.0%} of the {name} limit is used')
                if info.get('isUsingOverage') or info.get('status') == 'rejected':
                    halt('the limit of the subscription is reached')
                    raise Failed('limit')
            if event['type'] == 'result':
                if event.get('is_error') or event['subtype'] != 'success':
                    raise Failed(str(event.get('result'))[:300])
                before, self.cost = self.cost, event['total_cost_usd']
                with lock:
                    state['spent'] += self.cost - before
                    if state['spent'] >= self.options.spend:
                        state['why'] = state['why'] or f'the runs reached ${state["spent"]:.2f}'
                        stop.set()
                u = event['usage']
                return event['result'], {
                    'models': sorted(event['modelUsage']), 'cost': round(self.cost - before, 6),
                    'input': u['input_tokens'], 'cache_write': u['cache_creation_input_tokens'],
                    'cache_read': u['cache_read_input_tokens'], 'output': u['output_tokens'],
                    'thinking': u.get('output_tokens_details', {}).get('thinking_tokens', 0)}
        raise Failed('claude ended early')

    def close(self):
        self.process.kill()
        self.process.wait()
        self.folder.cleanup()


class Fake:
    """Answers with nothing, then with a mistake, then with a stored solution."""

    def __init__(self, task, language, group):
        name = {'python': 'a.py', 'typescript': 'b.ts'}.get(language)
        good = read('tasks', group, task, name) if name else 'void main() { print("hello"); }'
        self.answers = ['I am not sure.', '```\nfor for\n```', f'Here it is:\n```x\n{good}```\n'] + [f'```\n{good}```'] * 2

    def ask(self, text):
        return self.answers.pop(0), {'models': ['fake'], 'cost': 0}

    def close(self):
        pass


def program_in(answer):
    blocks = re.findall(r'^```[^\n]*\n(.*?)^```', answer, re.S | re.M)
    return max(blocks, key=len) if blocks else None


def question(group, task, tests):
    text = read('tasks', group, task, 'task.md') + '\n'
    for i, t in enumerate(tests[:EXAMPLES]):
        text += f'\n## Example {i + 1}\n\nInput:\n```\n{t["input"]}```\n'
        text += f'Output:\n```\n{t["output"]}```\n' if t['output'] is not None else 'The program must stop with an error.\n'
    return text


def complaint(built, runs, tests):
    """What the AI is told about a failed attempt."""
    if not built['built']:
        return 'It does not compile:\n```\n' + built['errors'][:6000] + '\n```'
    text = ''
    for i, (r, t, v) in enumerate(zip(built['runs'], tests, runs)):
        if v == 'right':
            continue
        text += f'Example {i + 1} fails. '
        if v == 'wrong':
            text += f'The program printed:\n```\n{r["out"][:2000]}\n```\n'
        elif v == 'slow':
            text += 'The program took more than 10 seconds.\n'
        else:
            text += f'The program stopped with exit code {r["code"]}:\n```\n{r["err"][:2000]}\n```\n'
    return text


def perform(group, model, task, language, repeat, options):
    tests = json.loads(read('tasks', group, task, 'tests.json'))
    system = SYSTEM.format(about=ABOUT[language])
    if language == 'mote':
        system += '\n' + open(os.path.join(HERE, '../../docs/SYNTAX.md'), encoding='utf-8').read()
    talk = Fake(task, language, group) if options.fake else Claude(model, system, options)
    record = {'model': model, 'effort': EFFORT, 'task': task, 'language': language, 'repeat': repeat,
              'accepted': False, 'attempts': [], 'hidden': []}
    try:
        say = question(group, task, tests)
        for _ in range(ATTEMPTS):
            answer, used = talk.ask(say)
            program = program_in(answer)
            attempt = {'program': program, 'result': 'no-program', 'errors': '', 'used': used}
            record['attempts'].append(attempt)
            if program is None:
                say = 'There is no code block in your answer. Answer with the complete program in a single code block.'
                continue
            built = judge(language, program, [t['input'] for t in tests])
            verdicts = [verdict(r, t['output']) for r, t in zip(built['runs'], tests)]
            shown = verdicts[:EXAMPLES]
            if built['built'] and all(v == 'right' for v in shown):
                attempt['result'] = 'accepted'
                record['accepted'] = True
                record['hidden'] = verdicts[EXAMPLES:]
                break
            attempt['result'] = 'not-built' if not built['built'] else next(v for v in shown if v != 'right')
            attempt['errors'] = complaint(built, shown, tests)
            say = attempt['errors'] + '\nAnswer with the complete corrected program.'
    finally:
        talk.close()
    return record


def options_of(names):
    p = argparse.ArgumentParser()
    for name in names:
        p.add_argument(name)
    p.add_argument('--repeats', type=int, default=1)
    p.add_argument('--spend', type=float, default=20)
    p.add_argument('--five-hours', type=float, default=0.8)
    p.add_argument('--week', type=float, default=0.8)
    p.add_argument('--only', default='')
    p.add_argument('--fake', action='store_true')
    return p.parse_args()


def run_all(folder, jobs, do, options):
    """Does each job that is not saved yet, and saves what `do` returns: a record, and a few words about it."""
    if options.fake:
        folder = tempfile.mkdtemp()
        jobs = [j for j in jobs if j[0] == MODELS[0]]
    os.makedirs(folder, exist_ok=True)
    for name in [n for n in os.listdir(folder) if n.endswith('.json')]:
        for a in json.load(open(os.path.join(folder, name)))['attempts']:
            state['spent'] += a['used']['cost']
    jobs = [(j, os.path.join(folder, '.'.join(map(str, j)) + '.json')) for j in jobs]
    jobs = [(j, f) for j, f in jobs if options.only in f and not os.path.exists(f)]
    print(f'{len(jobs)} runs to do', flush=True)

    def one(job, path):
        if stop.is_set():
            return
        try:
            record, words = do(*job)
        except Failed as e:
            print('not saved:', *job, e, flush=True)
            return
        with open(path + '.part', 'w', encoding='utf-8') as f:
            json.dump(record, f, indent=1, ensure_ascii=False)
            f.write('\n')
        os.rename(path + '.part', path)
        print(*job, f'attempts {len(record["attempts"])}', words, f'| ${state["spent"]:.2f}, 5 hours '
              f'{state.get("five_hour", 0):.0%}, week {state.get("seven_day", 0):.0%}', flush=True)

    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        for f in [pool.submit(one, *j) for j in jobs]:
            f.result()
    print('stopped: ' + state['why'] if state['why'] else 'done', flush=True)


def main():
    options = options_of(['group'])
    # All languages of a task come together, so that an early end leaves complete comparisons.
    jobs = [(m, t, l, n) for n in range(1, options.repeats + 1) for m in reversed(MODELS) for t in tasks(options.group)
            for l in LANGUAGES]

    def do(*job):
        record = perform(options.group, *job, options)
        return record, f'hidden {record["hidden"].count("right")}/10' if record['accepted'] else 'not accepted'
    run_all(os.path.join(HERE, 'results', options.group), jobs, do, options)


if __name__ == '__main__':
    main()
