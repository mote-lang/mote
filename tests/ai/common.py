"""Shared by the programs of the test: where things are, and how a program is judged."""
import json, os, subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
LANGUAGES = ['mote', 'rust', 'python', 'typescript']
EXAMPLES = 3  # the first tests of a task are its visible examples, and the others stay hidden


def tasks(group):
    folder = os.path.join(HERE, 'tasks', group)
    return sorted(d for d in os.listdir(folder) if os.path.isdir(os.path.join(folder, d)))


def read(*path):
    with open(os.path.join(HERE, *path), encoding='utf-8') as f:
        return f.read()


def judge(language, program, inputs):
    """Compiles and runs a program in a new container without a network, as a user without rights."""
    job = json.dumps({'language': language, 'program': program, 'inputs': inputs})
    r = subprocess.run(['docker', 'run', '--rm', '-i', '--network', 'none', '--read-only', '--tmpfs',
                        '/tmp:exec,size=512m,mode=1777', '--memory', '1g', '--memory-swap', '1g', '--cpus', '2',
                        '--pids-limit', '200', '--cap-drop', 'ALL', '--security-opt', 'no-new-privileges',
                        'mote-ai'], input=job, capture_output=True, text=True, timeout=400)
    if r.returncode != 0:
        raise RuntimeError('the container failed: ' + r.stderr[-500:])
    return json.loads(r.stdout)


def same(got, expected):
    """Compares output by lines. Spaces at the end of a line and empty lines at the end do not count."""
    def lines(text):
        return '\n'.join(line.rstrip() for line in text.split('\n')).rstrip('\n')
    return lines(got) == lines(expected)


def verdict(run, expected):
    """right, wrong (it printed something else without an error), stopped, or slow. None expects an error."""
    if run['code'] is None:
        return 'slow'
    if run['code'] != 0:
        return 'right' if expected is None else 'stopped'
    return 'right' if expected is not None and same(run['out'], expected) else 'wrong'
