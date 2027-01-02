#!/usr/bin/env python3
"""python3 tests/ai/report.py GROUP: shows the saved results as tables."""
import collections, json, os, re, sys
from common import HERE, LANGUAGES

OWNERSHIP = {'mote': {'used-after-move', 'moved-in-loop', 'move-borrowed', 'move-part', 'still-lent', 'stored-borrow',
                      'missing-mark', 'wrong-mark', 'ref-not-needed', 'not-mutable', 'borrow-spelling'},
             'rust': {'E0106', 'E0133', 'E0373', 'E0381', 'E0382', 'E0384', 'E0499', 'E0502', 'E0503', 'E0505', 'E0506',
                      'E0507', 'E0515', 'E0594', 'E0596', 'E0597', 'E0716', 'E0621'}}
folder = os.path.join(HERE, 'results', sys.argv[1])
runs = [json.load(open(os.path.join(folder, f))) for f in sorted(os.listdir(folder)) if f.endswith('.json')]
print(f'{"model":18}{"language":12}{"runs":>5}{"accepted":>9}{"solved":>7}{"first try":>10}{"silent":>7}{"stopped":>8}'
      f'{"attempts":>9}{"output":>8}{"cost":>8}')
for model in sorted({r['model'] for r in runs}):
    for language in LANGUAGES:
        rs = [r for r in runs if r['model'] == model and r['language'] == language]
        if not rs:
            continue
        solved = [r for r in rs if r['accepted'] and set(r['hidden']) == {'right'}]
        used = [a['used'] for r in rs for a in r['attempts']]
        print(f'{model:18}{language:12}{len(rs):5}{sum(r["accepted"] for r in rs):9}{len(solved):7}'
              f'{sum(len(r["attempts"]) == 1 for r in solved):10}{sum("wrong" in r["hidden"] for r in rs):7}'
              f'{sum(bool({"stopped", "slow"} & set(r["hidden"])) for r in rs):8}{len(used) / len(rs):9.2f}'
              f'{sum(u["output"] for u in used) // len(rs):8}{sum(u["cost"] for u in used):8.2f}')
print('\nfailed attempts, with the codes of the errors; * marks ownership')
for language in LANGUAGES:
    causes, failed = collections.Counter(), 0
    for r in runs:
        for a in r['attempts'] if r['language'] == language else []:
            if a['result'] == 'accepted':
                continue
            failed += 1
            codes = set(re.findall(r'error(?: TS|\[| \[)([A-Za-z0-9-]+)', a['errors'])) if a['result'] == 'not-built' else set()
            for c in codes or {a['result']}:
                causes[c + ('*' if c in OWNERSHIP.get(language, ()) else '')] += 1
    print(f'{language:12}{failed:3}  ' + ', '.join(f'{k} {n}' for k, n in causes.most_common(20)))
