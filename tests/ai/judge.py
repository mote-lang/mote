"""Runs inside the container. Reads a program and inputs as JSON, compiles the program, runs it once for each
input, and writes what happened as JSON. It never knows the expected answers."""
import json, os, subprocess, sys

SECONDS = 10
BUILD = {
    'mote': ('main.mt', ['/mote/bin/mote', 'build', 'main.mt', '-o', 'main'], ['./main']),
    'rust': ('main.rs', ['rustc', '--edition', '2021', '-O', '-C', 'overflow-checks=on', '--cap-lints', 'allow',
                         'main.rs', '-o', 'main'], ['./main']),
    'python': ('main.py', None, ['python3', 'main.py']),
    'typescript': ('main.ts', ['node', '/usr/local/lib/node_modules/typescript/bin/tsc', '--strict', '--target',
                               'es2023', '--module', 'commonjs', '--typeRoots',
                               '/usr/local/lib/node_modules/@types', '--types', 'node', '--outDir', 'out',
                               'main.ts'], ['node', 'out/main.js']),
}


def run(command, text, seconds):
    """Returns the exit code (None if it took too long), the output and the errors."""
    try:
        r = subprocess.run(command, input=text.encode(), capture_output=True, timeout=seconds)
        return r.returncode, r.stdout.decode('utf-8', 'replace'), r.stderr.decode('utf-8', 'replace')
    except subprocess.TimeoutExpired:
        return None, '', f'stopped after {seconds} seconds'


job = json.load(sys.stdin)
os.makedirs('/tmp/w')
os.chdir('/tmp/w')
name, build, start = BUILD[job['language']]
with open(name, 'w') as f:
    f.write(job['program'])
result = {'built': True, 'errors': '', 'runs': []}
if build:
    code, out, err = run(build, '', 120)
    result['built'] = code == 0
    result['errors'] = '' if code == 0 else (out + err)[:20000]
if result['built']:
    for text in job['inputs']:
        code, out, err = run(start, text, SECONDS)
        result['runs'].append({'code': code, 'out': out[:1000000], 'err': err[:3000]})
json.dump(result, sys.stdout)
