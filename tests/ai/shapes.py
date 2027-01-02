"""The function `solve` of each task, for the test of contracts: its parameters, its result, and how the text of an input
and of an answer becomes their values. A contract can then judge the answer of a program in any language."""
import re

GROUP = {t: g for g, ts in {
    'trial': 'accounts brackets json playlist roman spiral table wildcard', 'trial2': 'files script sheet',
    'contracts': 'common jobs orders queue records stock sudoku weight wrap'}.items() for t in ts.split()}

COMMANDS = ('', 'List<String> solve(ref List<String> commands)', '`commands` has the lines of the input, and the result '
            'the lines of the output.')

# structs, the head of the function, and what the parameters and the result mean
SHAPES = {
    'accounts': ('struct Account {\n    String name;\n    long amount;\n}\n\nstruct Answer {\n    List<int> refused;\n'
                 '    List<Account> open;\n    long total;\n}', 'Answer solve(ref List<String> commands)',
                 '`commands` has the lines of the input. In the result, `refused` has the numbers L of the lines '
                 '`line L refused`, `open` the printed accounts, and `total` the number T, all in the order of the output.'),
    'brackets': ('', 'List<String> solve(ref List<String> texts)', '`texts` has the N lines without the count, and the '
                 'result the lines of the output.'),
    'common': ('', 'List<int> solve(ref List<int> a, ref List<int> b)', '`a` and `b` are the two lists without their '
               'counts. The result has the numbers of the longest common part, and is an empty list if there are none.'),
    'files': COMMANDS,
    'jobs': ('struct Rule {\n    String before;\n    String after;\n}\n\nstruct Answer {\n    List<String> order;\n'
             '    List<String> never;\n}', 'Answer solve(ref List<String> names, ref List<Rule> rules)',
             '`names` is the first line of the input. A line `A B` is the rule with A in `before` and B in `after`. The '
             'result has the jobs after `order:` and those after `never:`, which is an empty list if that line is missing.'),
    'json': ('', 'String solve(ref String text)', '`text` is the whole input, and the result the whole output, without '
             'the line end after its last line.'),
    'orders': ('struct Customer {\n    int number;\n    String name;\n}\n\nstruct Order {\n    int number;\n    long amount;\n'
               '}\n\nstruct Line {\n    String name;\n    int count;\n    long total;\n    long largest;\n}\n\nstruct Answer {\n'
               '    List<Line> customers;\n    List<int> unknown;\n    long sum;\n}',
               'Answer solve(ref List<Customer> customers, ref List<Order> orders)', 'In the result, `customers` has the '
               'lines of the customers, `unknown` the numbers C, and `sum` the number S, all in the order of the output.'),
    'playlist': ('', 'List<String> solve(ref List<int> start, ref List<String> commands)', '`start` is the first list '
                 'without its count, `commands` has the other lines of the input, and the result the lines of the output.'),
    'queue': ('struct Answer {\n    List<String> printed;\n    int waiting;\n}', 'Answer solve(ref List<String> commands)',
              '`commands` has the lines of the input. In the result, `printed` has the lines of the output except the '
              'last, and `waiting` is the number K.'),
    'records': ('struct Person {\n    String name;\n    int age;\n    int points;\n}\n\nstruct Answer {\n'
                '    List<Person> sorted;\n    List<String> first;\n}',
                'Answer solve(ref String rule1, ref String rule2, ref List<Person> people)', '`rule1` and `rule2` are the '
                'rules, such as `+age`. In the result, `first` has the names after `first:`, and is an empty list if '
                'there are no records.'),
    'roman': ('struct Answer {\n    List<String> lines;\n    long sum;\n}', 'Answer solve(ref List<String> lines)',
              '`lines` has the lines of the input. In the result, `lines` has the lines of the output except the last, '
              'and `sum` is the number S.'),
    'script': ('', 'List<String> solve(ref String program)', '`program` is the whole input, and the result has the lines '
               'of the output.'),
    'sheet': COMMANDS,
    'spiral': ('', 'List<int> solve(ref List<List<int>> grid)', '`grid` has the R rows with C numbers each. If R or C is '
               '0, it is an empty list. The result has the printed numbers.'),
    'stock': ('struct Change {\n    String kind;\n    String item;\n    long count;\n}\n\nstruct Item {\n    String name;\n'
              '    long here;\n    long sold;\n}\n\nstruct Answer {\n    List<Item> items;\n    int refused;\n}',
              'Answer solve(ref List<Change> changes)', '`kind` is "deliver", "sell" or "return". In the result, `items` '
              'has the lines of the items: the name, the pieces in stock, and the pieces sold minus those returned. '
              '`refused` is the number R.'),
    'sudoku': ('', 'List<List<int>> solve(ref List<List<int>> given)', '`given` has 9 rows of 9 numbers, with 0 for an '
               'empty place. The result is the solution in the same form, or an empty list if there is none.'),
    'table': ('', 'List<String> solve(ref List<String> lines)', '`lines` has the lines of the input, and the result the '
              'lines of the output.'),
    'weight': ('struct Thing {\n    int weight;\n    long value;\n}', 'long solve(int limit, ref List<Thing> things)',
               '`limit` is W, and the result is the largest total value.'),
    'wildcard': ('struct Pair {\n    String pattern;\n    String text;\n}\n\nstruct Answer {\n    List<boolean> fits;\n'
                 '    int matches;\n}', 'Answer solve(ref List<Pair> pairs)', 'In the result, `fits` has true for each '
                 '`yes` and false for each `no`, and `matches` is the number M.'),
    'wrap': ('', 'List<String> solve(int width, ref List<String> lines)', '`lines` has the lines of the input after the '
             'first, and the result the lines of the output. It is an empty list if nothing is printed.'),
}


def rows(text):
    """The lines of a text, without the empty piece after the last line end."""
    out = text.split('\n')
    return out[:-1] if out[-1] == '' else out


def whole(text):
    if not re.fullmatch(r'-?\d+', text):
        raise ValueError(text)
    return int(text)


def last(line, word):
    """The number in a last line such as `total 5`."""
    a, b = line.split(' ')
    if a != word:
        raise ValueError(line)
    return whole(b)


def after(line, word):
    w = line.split(' ')
    if w[0] != word:
        raise ValueError(line)
    return w[1:]


def need(ok):
    if not ok:
        raise ValueError('not in the form of an answer')


def given(task, text):
    """The values of the parameters. Structs are tuples."""
    ls = rows(text)
    if task in ('accounts', 'files', 'queue', 'roman', 'sheet', 'table'):
        return [ls]
    if task in ('json', 'script'):
        return [text]
    if task == 'brackets':
        need(len(ls) == whole(ls[0]) + 1)
        return [ls[1:]]
    if task == 'playlist':
        start = [whole(x) for x in ls[0].split()]
        need(len(start) == start[0] + 1)
        return [start[1:], ls[1:]]
    w = [l.split() for l in ls]
    if task == 'common':
        a, b = [[whole(x) for x in l] for l in w]
        need(len(a) == a[0] + 1 and len(b) == b[0] + 1)
        return [a[1:], b[1:]]
    if task == 'jobs':
        need(all(a in w[0] and b in w[0] for a, b in w[1:]))
        return [w[0], [(a, b) for a, b in w[1:]]]
    if task == 'orders':
        n = whole(w[0][0])
        need(len(w) > n)
        return [[(whole(a), b) for a, b in w[1:n + 1]], [(whole(a), whole(b)) for a, b in w[n + 1:]]]
    if task == 'records':
        one, two = w[0]
        need(all(x[0] in '+-' and x[1:] in ('name', 'age', 'points') for x in (one, two)) and one[1:] != two[1:])
        return [one, two, [(a, whole(b), whole(c)) for a, b, c in w[1:]]]
    if task == 'spiral':
        r, c = map(whole, w[0])
        grid = [[whole(x) for x in l] for l in w[1:]] if r and c else []
        need(r * c == 0 or len(grid) == r and all(len(l) == c for l in grid))
        return [grid]
    if task == 'stock':
        need(all(k in ('deliver', 'sell', 'return') for k, _, _ in w))
        return [[(k, i, whole(n)) for k, i, n in w]]
    if task == 'sudoku':
        need(len(ls) == 9 and all(re.fullmatch(r'[1-9.]{9}', l) for l in ls))
        return [[[int(c.replace('.', '0')) for c in l] for l in ls]]
    if task == 'weight':
        need(len(w) == whole(w[0][1]) + 1)
        return [whole(w[0][0]), [(whole(a), whole(b)) for a, b in w[1:]]]
    if task == 'wildcard':
        return [[(a, b) for a, b in w]]
    if task == 'wrap':
        return [whole(ls[0]), ls[1:]]
    raise KeyError(task)


def answered(task, text):
    """The value of the result. Fails with ValueError if the text does not have the form of an answer."""
    text = '\n'.join(l.rstrip() for l in text.split('\n')).rstrip('\n')  # as in common.same
    ls = text.split('\n') if text else []
    if task in ('brackets', 'files', 'playlist', 'script', 'sheet', 'table', 'wrap'):
        return ls
    if task == 'json':
        return text
    if task == 'common':
        need(len(ls) == 2)
        part = [] if ls[1] == 'empty' else [whole(x) for x in ls[1].split(' ')]
        need(len(part) == whole(ls[0]))
        return part
    if task == 'spiral':
        need(len(ls) <= 1)
        return [whole(x) for x in text.split(' ')] if text else []
    if task == 'sudoku':
        need(text == 'none' or len(ls) == 9 and all(re.fullmatch(r'[1-9]{9}', l) for l in ls))
        return [] if text == 'none' else [[int(c) for c in l] for l in ls]
    if task == 'weight':
        return whole(text)
    need(ls)
    if task == 'accounts':
        refused = [l for l in ls if l.startswith('line ') and l.endswith(' refused')]
        need(ls[:len(refused)] == refused)
        return [whole(l.split(' ')[1]) for l in refused], [(a, whole(b)) for a, b in (
            l.split(' ') for l in ls[len(refused):-1])], last(ls[-1], 'total')
    if task == 'jobs':
        need(len(ls) <= 2)
        return after(ls[0], 'order:'), after(ls[1], 'never:') if len(ls) == 2 else []
    if task == 'orders':
        unknown = [l for l in ls[:-1] if l.startswith('unknown ') and l.count(' ') == 1]
        customers = ls[:len(ls) - 1 - len(unknown)]
        need(ls[len(customers):-1] == unknown)
        return [(a, whole(b), whole(c), whole(d)) for a, b, c, d in (l.split(' ') for l in customers)], [
            last(l, 'unknown') for l in unknown], last(ls[-1], 'sum')
    if task == 'queue':
        return ls[:-1], last(ls[-1], 'waiting')
    if task == 'records':
        first = after(ls[-1], 'first:')
        people = [(a, whole(b), whole(c)) for a, b, c in (l.split(' ') for l in ls[:-1])]
        need(people or first == ['none'])
        return people, first if people else []
    if task == 'roman':
        return ls[:-1], last(ls[-1], 'sum')
    if task == 'stock':
        return [(a, whole(b), whole(c)) for a, b, c in (l.split(' ') for l in ls[:-1])], last(ls[-1], 'refused')
    if task == 'wildcard':
        need(all(l in ('yes', 'no') for l in ls[:-1]))
        return [l == 'yes' for l in ls[:-1]], last(ls[-1], 'matches')
    raise KeyError(task)


# ---- From Python to Mote: one line for each number, text or boolean, and one with the count before each list.

def wire(value):
    if isinstance(value, bool):
        return ['true' if value else 'false']
    if isinstance(value, int):
        return [str(value)]
    if isinstance(value, str):
        return [value.replace('\\', '\\\\').replace('\n', '\\n')]
    if isinstance(value, tuple):
        return [l for v in value for l in wire(v)]
    return [str(len(value))] + [l for v in value for l in wire(v)]


def job(task, text, answer):
    """The input for a program with a contract: the parameters, then the answer that it has to judge."""
    return ''.join(l + '\n' for v in given(task, text) + [answered(task, answer)] for l in wire(v))


def parts(task):
    structs, head, _ = SHAPES[task]
    result, params = re.fullmatch(r'(.*?) solve\((.*)\)', head).groups()
    params = [re.fullmatch(r'(ref )?(.*) (\w+)', p).groups() for p in re.split(r', (?=ref |int )', params)]
    fields = {name: re.findall(r'^    (.*) (\w+);$', body, re.M)
              for name, body in re.findall(r'struct (\w+) \{\n(.*?)\n\}', structs, re.S)}
    return fields, result, params


def reader(type_):
    return 'wire' + re.sub(r'\W', '', type_)


def assemble(task, answer):
    """Turns what the AI wrote into a program that reads a job. Returns None if `solve` is not in the agreed form."""
    _, head, _ = SHAPES[task]
    fields, result, params = parts(task)
    at = answer.find(head)
    body = re.compile(r'\{\s*\.\.\.\s*\}').search(answer, at) if at >= 0 else None
    if body is None:
        return None
    program = (answer[:at] + head[:-1] + ', ref List<String> wireLines, int wireStart)' + answer[at + len(head):body.start()]
               + '{\n    mut int wireAt = wireStart;\n    return ' + reader(result)
               + '(ref wireLines, mut ref wireAt);\n}' + answer[body.end():])
    made, code = set(), []

    def make(t):
        if t in made:
            return
        made.add(t)
        start = f'{t} {reader(t)}(ref List<String> wireLines, mut ref int wireAt) {{\n'
        if t.startswith('List<'):
            item = t[5:-1]
            make('int')
            make(item)
            code.append(start + f'    int count = {reader("int")}(ref wireLines, mut ref wireAt);\n    mut {t} items = [];\n'
                        f'    for (int i = 0; i < count; i++) {{\n'
                        f'        add(mut ref items, {reader(item)}(ref wireLines, mut ref wireAt));\n    }}\n'
                        '    return items;\n}\n')
        elif t in fields:
            text = ''
            for ft, name in fields[t]:
                make(ft)
                text += f'    {ft} {name} = {reader(ft)}(ref wireLines, mut ref wireAt);\n'
            code.append(start + text + f'    return {t} {{ {", ".join(f"{n}: {n}" for _, n in fields[t])} }};\n}}\n')
        else:
            value = {'int': 'toInt(wireNumber(ref line))', 'long': 'wireNumber(ref line)',
                     'boolean': 'line == "true"', 'String': 'wireText(ref line)'}[t]
            code.append(start + f'    String line = copy(ref wireLines[wireAt]);\n    wireAt += 1;\n    return {value};\n}}\n')

    main = 'void main() {\n    List<String> wireLines = wireInput();\n    mut int wireAt = 0;\n'
    for _, t, name in params:
        make(t)
        main += f'    {t} {name} = {reader(t)}(ref wireLines, mut ref wireAt);\n'
    make(result)
    main += (f'    {result} wireAnswer = solve({", ".join((r or "") + n for r, _, n in params)}, ref wireLines, wireAt);\n'
             '    print("holds");\n}\n')
    code.append('''String wireText(ref String line) {
    mut List<String> out = [];
    mut boolean marked = false;
    for (ref String c : chars(ref line)) {
        if (marked) {
            add(mut ref out, pick(c == "n"));
            marked = false;
        } else if (c == "\\\\") {
            marked = true;
        } else {
            add(mut ref out, copy(ref c));
        }
    }
    return join(ref out, "");
}

List<String> wireInput() {
    switch (readInput()) {
        case Ok(text) -> { return split(ref text, "\\n"); }
        case Fail(why) -> { stop(ref why); }
    }
}

long wireNumber(ref String line) {
    switch (parseLong(ref line)) {
        case Ok(n) -> { return n; }
        case Fail(why) -> { stop(ref why); }
    }
}

String pick(boolean end) {
    if (end) {
        return "\\n";
    }
    return "\\\\";
}
'''.replace('pick(', 'wirePick('))
    return program + '\n' + '\n'.join(code) + '\n' + main
