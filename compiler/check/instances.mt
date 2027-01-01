// Functions for any type, such as `void reverse<T>(...)`. The checker has checked each of them once, for every `T`.
// Here, each type that is really used gets a copy of the function in the tree, with the type in place of `T`. Such a
// copy is an ordinary function, so the generator needs to know nothing about all this.

import messages;
import syntax;
import typing;
import check/checker;
import check/program;

// What is added to the numbers of the expressions and types of a function to get those of its copy.
struct Shift { int exprs; int types; }

int moved(int number, int by) {
    if (number < 0) { return number; }
    return number + by;
}

// The number of a type parameter, or -1.
int parameterOf(ref syntax.Tree p, int node, ref List<syntax.TypeParam> params) {
    if (node < 0 || p.types[node].prefix != "") { return -1; }
    for (int k = 0; k < params.length; k++) {
        if (params[k].name == p.types[node].name) { return k; }
    }
    return -1;
}

void shiftBlock(ref syntax.Tree p, mut ref List<syntax.Stmt> block, ref Shift by, ref List<syntax.TypeParam> params) {
    for (mut ref syntax.Stmt s : block) {
        // `for (T x : items)` takes the list, even if the items turn out to be numbers: the checker counted on it.
        if (s.kind == "each" && s.mark == "" && parameterOf(ref p, s.type, ref params) >= 0) { s.op = "take"; }
        s.type = moved(s.type, by.types);
        s.target = moved(s.target, by.exprs);
        s.value = moved(s.value, by.exprs);
        s.condition = moved(s.condition, by.exprs);
        s.step = moved(s.step, by.exprs);
        shiftBlock(ref p, mut ref s.body, ref by, ref params);
        for (mut ref syntax.Arm a : s.arms) {
            a.condition = moved(a.condition, by.exprs);
            shiftBlock(ref p, mut ref a.body, ref by, ref params);
        }
    }
}

// Adds a copy of function `f` with these types, and returns its number.
int makeInstance(mut ref syntax.Tree p, mut ref checker.Checker c, int f, ref List<int> types) {
    List<syntax.TypeParam> params = copy(ref p.decls[f].type_params);
    mut syntax.Decl d = copy(ref p.decls[f]);
    Shift by = Shift { exprs: p.exprs.length - d.first_expr, types: p.types.length - d.first_type };
    for (int i = d.first_type; i < d.end_type; i++) {
        int k = parameterOf(ref p, i, ref params);
        mut syntax.TypeNode t = copy(ref p.types[i]);
        t.first = moved(t.first, by.types);
        t.second = moved(t.second, by.types);
        add(mut ref p.types, t);
        mut int known = 0;
        if (k >= 0) { known = types[k]; }
        add(mut ref c.types.written, known);
    }
    for (int i = d.first_expr; i < d.end_expr; i++) {
        mut syntax.Expr x = copy(ref p.exprs[i]);
        x.left = moved(x.left, by.exprs);
        x.right = moved(x.right, by.exprs);
        for (mut ref syntax.Item item : x.items) { item.value = moved(item.value, by.exprs); }
        add(mut ref p.exprs, x);
        add(mut ref c.expr_type, 0);
        add(mut ref c.expr_to, 0);
    }
    d.type_params = [];
    d.result = moved(d.result, by.types);
    for (mut ref syntax.Param param : d.params) { param.type = moved(param.type, by.types); }
    for (mut ref syntax.Contract k : d.contracts) { k.value = moved(k.value, by.exprs); }
    shiftBlock(ref p, mut ref d.body, ref by, ref params);
    d.end_expr = d.end_expr + by.exprs;
    d.first_expr = d.first_expr + by.exprs;
    d.end_type = d.end_type + by.types;
    d.first_type = d.first_type + by.types;
    add(mut ref p.decls, d);
    add(mut ref c.acts, false);
    add(mut ref c.callees, []);
    int made = p.decls.length - 1;
    for (ref syntax.Param param : p.decls[made].params) { checker.resolve(ref p, mut ref c, param.type); }
    checker.resolve(ref p, mut ref c, p.decls[made].result);
    return made;
}

// What the checker says about a copy, although nothing is wrong: a number in place of `T` may be lent with a mark, and
// a value may turn out to be a `Result` that nobody looks at.
boolean isHarmless(ref String code) { return code == "ref-not-needed" || code == "unused-result"; }

// Makes every copy that the program needs. Checking a copy can ask for more of them.
public void makeInstances(mut ref syntax.Tree p, mut ref checker.Checker c) {
    mut Map<String, int> known = Map {};
    int first = p.exprs.length;
    mut int i = 0;
    while (i < c.wants.length) {
        checker.Want want = copy(ref c.wants[i]);
        i += 1;
        mut String key = toString(want.to);
        for (int type : want.types) { key += " " + toString(type); }
        mut int made = orElse(get(ref known, ref key), -1);
        if (made < 0) {
            if (known.length == 1000 || p.exprs.length - first > 500_000) {
                messages.report(mut ref c.errors, p.exprs[want.call].at, "too-many-types",
                                "This function is used with too many different types.",
                                "Check that it does not call itself with a larger type each time.",
                                ref p.exprs[want.call].text);
                return;
            }
            made = makeInstance(mut ref p, mut ref c, want.to, ref want.types);
            put(mut ref known, key, made);
            program.checkFunction(ref p, mut ref c, made);
            for (ref messages.Error error : c.errors.list) {
                if (error.code == "too-many-types") { return; }
                if (!isHarmless(ref error.code)) {      // a mistake in the compiler. Better this than wrong machine code
                    stop("the copy of a function has an error that the function itself does not have: " + error.code);
                }
            }
            c.errors.list = [];
        }
        put(mut ref c.made, want.call, made);
    }
}
