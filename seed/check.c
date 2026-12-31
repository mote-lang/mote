// Checks types, ownership and contracts. It visits every expression in the order in which the
// generated code will evaluate it, because its idea of what has been moved depends on that order.
#include "mote.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    Str name;
    Pos pos;
    int type;
    bool can_change, borrowed, used;
    Pos moved, ever_moved; // line 0 if it was not
} Var;

// A place is a variable and the fields after it, up to the first `[`. Behind that, everything counts
// as the whole list, because the position is only known when the program runs.
typedef struct {
    int var;
    Str *fields;
    int n;
} Place;

typedef enum { READ, CHANGE, MOVE, LEND_READ, LEND_CHANGE } Access;
typedef enum {
    LOAN_READ,     // may be read
    LOAN_ARGUMENT, // `mut ref` in a call whose arguments are still being worked out: may be read
    LOAN_CHANGE,   // may not be used at all
} LoanKind;

typedef struct {
    Place place;
    LoanKind kind;
    int call;
    Pos pos;
} Loan;

typedef struct { // what is known at one point of a function
    bool reached;
    int n;
    Pos *moved;
} State;

typedef struct Loop {
    struct Loop *outer;
    State leave, again; // joined from every `break` and every `continue`
} Loop;

typedef struct Todo { // calls in contracts, checked once all functions are known
    struct Todo *next;
    Expr *call;
    Decl *to;
} Todo;

typedef struct {
    Program *program;
    Var *vars;
    int var_count, var_cap;
    Loan *loans;
    int loan_count, loan_cap;
    int calls; // numbers the calls, to tell the arguments of one from another
    bool reached;
    bool in_contract;
    Loop *loop;
    Decl *function;
    Todo *todo;
} Checker;

static const Str none = {0};

static int check_expr(Checker *c, Expr *e, int want, bool take);
static int check_value(Checker *c, Expr *e, int want);
static int look(Checker *c, Expr *e, int want);
static void check_block(Checker *c, Stmt *s);

// ---- Variables ----

static int find_var(Checker *c, Str name) {
    for (int i = c->var_count - 1; i >= 0; i--)
        if (same(c->vars[i].name, name)) return i;
    return -1;
}

static Var *declare(Checker *c, Str name, Pos pos, int type, bool can_change, bool borrowed) {
    int old = find_var(c, name);
    if (old >= 0)
        report_related(pos, "repeated-name", "A variable with this name is still in use.",
                       "Choose another name.", name, c->vars[old].pos);
    if (c->var_count == c->var_cap) {
        Var *bigger = alloc(sizeof(Var) * (size_t)(c->var_cap * 2 + 32));
        if (c->vars) memcpy(bigger, c->vars, sizeof(Var) * (size_t)c->var_count);
        c->vars = bigger;
        c->var_cap = c->var_cap * 2 + 32;
    }
    Var *v = &c->vars[c->var_count++];
    *v = (Var){.name = name, .pos = pos, .type = type, .can_change = can_change, .borrowed = borrowed};
    return v;
}

// Ends a scope: forgets its variables.
static void end_scope(Checker *c, int n) {
    for (int i = n; i < c->var_count; i++) {
        Var *v = &c->vars[i];
        if (!v->used && !v->borrowed && type_info(v->type).kind == TY_RESULT)
            report(v->pos, "unused-result", "This `Result` is never looked at, so a failure would be lost.",
                   "Use `?` or a `switch`.", v->name);
    }
    c->var_count = n;
}

// ---- States ----

static State save(Checker *c) {
    State s = {c->reached, c->var_count, alloc(sizeof(Pos) * (size_t)(c->var_count + 1))};
    for (int i = 0; i < s.n; i++) s.moved[i] = c->vars[i].moved;
    return s;
}

static void restore(Checker *c, State s) {
    c->reached = s.reached;
    for (int i = 0; i < s.n && i < c->var_count; i++) c->vars[i].moved = s.moved[i];
}

// Adds the current state to `s`: a variable that was moved on one way here counts as moved.
static void join(Checker *c, State *s) {
    if (!c->reached) return;
    if (!s->reached) {
        int n = s->n;
        *s = save(c);
        s->n = n;
        return;
    }
    for (int i = 0; i < s->n; i++)
        if (!s->moved[i].line) s->moved[i] = c->vars[i].moved;
}

static State unreached(Checker *c) {
    State s = save(c);
    s.reached = false;
    return s;
}

// ---- Places and loans ----

static bool find_place(Checker *c, Expr *e, Place *p) {
    int n = 0;
    Expr *root = e;
    for (; root->kind != E_NAME; root = root->left) n++;
    *p = (Place){find_var(c, root->text), alloc(sizeof(Str) * (size_t)(n + 1)), n};
    for (int i = n - 1; i >= 0; i--, e = e->left) {
        if (e->kind == E_INDEX) p->n = i;
        else p->fields[i] = e->text;
    }
    return p->var >= 0;
}

static bool overlap(Place a, Place b) {
    if (a.var != b.var) return false;
    for (int i = 0; i < a.n && i < b.n; i++)
        if (!same(a.fields[i], b.fields[i])) return false;
    return true;
}

static void add_loan(Checker *c, Place place, LoanKind kind, int call, Pos pos) {
    if (c->loan_count == c->loan_cap) {
        Loan *bigger = alloc(sizeof(Loan) * (size_t)(c->loan_cap * 2 + 32));
        if (c->loans) memcpy(bigger, c->loans, sizeof(Loan) * (size_t)c->loan_count);
        c->loans = bigger;
        c->loan_cap = c->loan_cap * 2 + 32;
    }
    c->loans[c->loan_count++] = (Loan){place, kind, call, pos};
}

static void lend(Checker *c, Expr *e, LoanKind kind, int call) {
    Place place;
    if (is_place(e) && find_place(c, e, &place)) add_loan(c, place, kind, call, e->pos);
}

static Pos start_of(Expr *e) {
    while (e->kind == E_FIELD || e->kind == E_INDEX) e = e->left;
    return e->pos;
}

// Checks that the place `e` may be used in this way now.
static void use(Checker *c, Expr *e, Access access, int call) {
    Place place;
    if (!find_place(c, e, &place)) return;
    Var *v = &c->vars[place.var];
    Pos pos = start_of(e);
    if (v->moved.line) {
        report_related(pos, "used-after-move", "This value was given away, so it cannot be used here.",
                       "Lend it with `ref` where it was given away, or give away a `copy(ref ...)`.",
                       v->name, v->moved);
        return;
    }
    if (access == CHANGE || access == LEND_CHANGE) {
        if (c->in_contract) {
            report(pos, "contract-changes", "A contract cannot change anything.", NULL, v->name);
            return;
        }
        if (e->kind == E_FIELD && type_info(e->left->type).kind != TY_STRUCT) {
            report(e->pos, "bad-assignment", "`length` cannot be changed like this.",
                   "Use functions such as `add` and `removeLast`.", none);
            return;
        }
        if (!v->can_change) {
            report_related(pos, "not-mutable", "This variable cannot change.",
                           v->borrowed ? "It was lent only to be read. Lend it with `mut ref` instead."
                                       : "Declare it with `mut`.",
                           v->name, v->pos);
            return;
        }
    }
    for (int i = c->loan_count - 1; i >= 0; i--) {
        Loan *l = &c->loans[i];
        if (!overlap(l->place, place)) continue;
        bool reads = access == READ || access == LEND_READ;
        if (l->kind == LOAN_READ && reads) continue;
        if (l->kind == LOAN_ARGUMENT && (access == READ || (access == LEND_READ && l->call != call)))
            continue;
        report_related(pos, "still-lent",
                       "This is still lent to a loop, a `switch`, or another part of this statement.",
                       "Use it before or after that, or use a copy.", v->name, l->pos);
        return;
    }
    if (access == MOVE) {
        if (c->in_contract)
            report(pos, "contract-changes", "A contract cannot take a value away.",
                   "Lend it with `ref`.", v->name);
        v->moved = v->ever_moved = pos;
    }
}

// ---- Types ----

static int resolve(Checker *c, Type *t) {
    static const int plain[] = {TY_INT, TY_LONG, TY_DOUBLE, TY_BYTE, TY_BOOLEAN};
    if (t->id) return t->id;
    if (t->kind == K_VOID) return t->id = TY_VOID;
    if (t->kind != T_TYPENAME) return t->id = plain[t->kind - K_INT];
    if (str_is(t->name, "String")) return t->id = TY_STRING;
    if (type_count() > 5000) {
        report(t->pos, "too-many-types", "This program has too many types.", NULL, none);
        return 0;
    }
    if (t->args[0]) {
        int a = resolve(c, t->args[0]), b = t->args[1] ? resolve(c, t->args[1]) : 0;
        if (!a || (t->args[1] && !b)) return 0;
        if (t->args[1] && !(is_copied(a) && a != TY_DOUBLE) && a != TY_STRING) {
            report_types(t->args[0]->pos, "bad-key-type", "This type cannot be the key of a map.",
                         "Use `int`, `long`, `byte`, `boolean` or `String`.", none, type_name(a));
            return 0;
        }
        TypeKind kind = str_is(t->name, "List") ? TY_LIST : str_is(t->name, "Map") ? TY_MAP
                      : str_is(t->name, "Option") ? TY_OPTION : TY_RESULT;
        return t->id = make_type(kind, NULL, a, b);
    }
    Decl *d = find_decl(c->program, D_STRUCT, t->name);
    if (d) return t->id = make_type(TY_STRUCT, d, 0, 0);
    d = find_decl(c->program, D_ENUM, t->name);
    if (d) return t->id = make_type(TY_ENUM, d, 0, 0);
    report(t->pos, "unknown-type", "There is no type with this name.", "Declare it, or check the spelling.",
           t->name);
    return 0;
}

static void mismatch(Pos pos, int want, int found) {
    TypeInfo f = type_info(found);
    const char *fix = NULL;
    if (is_number(want) && is_number(found))
        fix = want == TY_INT    ? "Convert it with `toInt(...)`."
            : want == TY_LONG   ? "Convert it with `toLong(...)`."
            : want == TY_DOUBLE ? "Convert it with `toDouble(...)`."
                                : "Convert it with `toByte(...)`.";
    else if (want == TY_STRING && is_copied(found)) fix = "Convert it with `toString(...)`.";
    else if (is_number(want) && found == TY_STRING) fix = "Convert it with `parseInt(...)` or similar.";
    else if (f.kind == TY_OPTION && f.a == want)
        fix = "Take the value out with `orElse`, `orStop`, `orFail` or a `switch`.";
    else if (f.kind == TY_RESULT && f.a == want) fix = "Take the value out with `?` or a `switch`.";
    else if (type_info(want).kind == TY_OPTION && type_info(want).a == found) fix = "Write `Some(...)`.";
    else if (type_info(want).kind == TY_RESULT && type_info(want).a == found) fix = "Write `Ok(...)`.";
    report_types(pos, "type-mismatch", "This value has the wrong type.", fix, type_name(want),
                 type_name(found));
}

// Does the whole number written as `digits` fit in the number type?
static bool literal_fits(Str digits, int type) {
    if (digits.n > 20) return false;
    char text[24] = {0};
    memcpy(text, digits.p, (size_t)digits.n);
    errno = 0;
    long long x = strtoll(text, NULL, 10);
    if (errno) return false;
    switch (type) {
    case TY_INT: return x >= -2147483648LL && x <= 2147483647LL;
    case TY_BYTE: return x >= 0 && x <= 255;
    case TY_DOUBLE: return x >= -9007199254740992LL && x <= 9007199254740992LL;
    default: return true;
    }
}

static bool widens(int from, int to) {
    return (from == TY_BYTE && (to == TY_INT || to == TY_LONG || to == TY_DOUBLE)) ||
           (from == TY_INT && (to == TY_LONG || to == TY_DOUBLE));
}

// Makes the value of `e` fit the wanted type, or reports why it does not.
static void fit(Expr *e, int want) {
    Str digits;
    if (!e->type || !want || e->type == want) return;
    if (is_number(want) && whole_literal(e, &digits)) {
        if (literal_fits(digits, want)) e->type = want;
        else report_types(e->pos, "does-not-fit", "This number is out of range for its type.", NULL,
                          type_name(want), digits);
        return;
    }
    if (widens(e->type, want)) e->to = want;
    else mismatch(e->pos, want, e->type);
}

static int value_type(Expr *e) { return e->to ? e->to : e->type; }

static int check_value(Checker *c, Expr *e, int want) {
    check_expr(c, e, want, true);
    fit(e, want);
    return value_type(e);
}

// Looks at a value without taking it, as operators do.
static int look(Checker *c, Expr *e, int want) {
    check_expr(c, e, want, false);
    fit(e, want);
    return value_type(e);
}

// ---- Expressions ----

// Finds the type of a place, without using it yet. `in_switch` allows `map[key]`.
static int check_place(Checker *c, Expr *e, bool in_switch) {
    if (e->kind == E_NAME) {
        int v = find_var(c, e->text);
        if (v < 0) {
            report(e->pos, "unknown-name", "There is no variable with this name here.",
                   "Declare it first, or check the spelling.", e->text);
            return 0;
        }
        c->vars[v].used = true;
        return e->type = c->vars[v].type;
    }
    int base = e->left->kind == E_NAME || e->left->kind == E_FIELD || e->left->kind == E_INDEX
                   ? check_place(c, e->left, false)
                   : check_expr(c, e->left, 0, false);
    TypeInfo t = type_info(base);
    if (e->kind == E_FIELD) {
        if (!base) return 0;
        if (t.kind == TY_STRUCT)
            for (Param *f = t.decl->params; f; f = f->next)
                if (same(f->name, e->text)) return e->type = f->type->id;
        if (str_is(e->text, "length")) {
            if (t.kind == TY_LIST || t.kind == TY_MAP) return e->type = TY_INT;
            if (t.kind == TY_STRING) {
                report(e->pos, "habit-length", "A `String` has no `length`.",
                       "Write `countBytes(ref text)` or `countChars(ref text)`.", none);
                return 0;
            }
        }
        report_types(e->pos, "unknown-field", "This value has no field with this name.", NULL, none,
                     type_name(base));
        return 0;
    }
    // Working out the position must not change the list that it belongs to.
    int loans = c->loan_count;
    lend(c, e->left, LOAN_READ, 0);
    if (t.kind == TY_MAP) {
        look(c, e->right, t.a);
        c->loan_count = loans;
        if (in_switch) return e->type = make_type(TY_OPTION, NULL, t.b, 0);
        report(e->pos, "map-index", "`map[key]` can be written only in `switch (ref ...)`.",
               "Use `get(ref map, key)` to read, or `put(mut ref map, key, value)` to store.", none);
        return 0;
    }
    check_value(c, e->right, TY_INT);
    c->loan_count = loans;
    if (t.kind == TY_LIST) return e->type = t.a;
    if (base)
        report_types(e->pos, "not-a-list", "Only a list or a map has items.",
                     base == TY_STRING ? "Use `chars` or `slice` for parts of a text." : NULL, none,
                     type_name(base));
    return 0;
}

static int binary_numbers(Expr *e, int l, int r) {
    Str digits;
    bool left = whole_literal(e->left, &digits) && l == TY_LONG;
    bool right = whole_literal(e->right, &digits) && r == TY_LONG;
    int wide = l == TY_DOUBLE || r == TY_DOUBLE ? TY_DOUBLE : l == TY_LONG || r == TY_LONG ? TY_LONG : TY_INT;
    if (wide == TY_DOUBLE && ((l == TY_LONG && !left) || (r == TY_LONG && !right))) {
        report(e->pos, "mixed-numbers", "A `long` does not become a `double` automatically.",
               "Convert it with `toDouble(...)`.", none);
        return 0;
    }
    fit(e->left, wide);
    fit(e->right, wide);
    return wide;
}

static int check_binary(Checker *c, Expr *e) {
    if (e->op == P_ANDAND || e->op == P_OROR) {
        check_value(c, e->left, TY_BOOLEAN);
        State before = save(c);
        check_value(c, e->right, TY_BOOLEAN);
        join(c, &before);
        restore(c, before);
        return TY_BOOLEAN;
    }
    int l = look(c, e->left, 0);
    int loans = c->loan_count;
    if (l && !is_copied(l)) lend(c, e->left, LOAN_READ, 0);
    int r = look(c, e->right, 0);
    c->loan_count = loans;
    bool compares = e->op >= P_EQ && e->op <= P_GE;
    int result = compares || e->op == P_LT || e->op == P_GT ? TY_BOOLEAN : 0;
    if (!l || !r) return result;
    if (is_number(l) && is_number(r)) {
        int wide = binary_numbers(e, l, r);
        return result ? result : wide;
    }
    if (l == r && l == TY_STRING && (result || e->op == P_PLUS)) return result ? result : TY_STRING;
    if (e->op == P_EQ || e->op == P_NE) {
        bool plain = l == TY_BOOLEAN;
        if (type_info(l).kind == TY_ENUM) {
            plain = true;
            for (int i = case_count(l) - 1; i >= 0; i--) plain = plain && !case_size(l, i);
        }
        if (l == r && plain) return result;
        if (l == r) {
            report_types(e->pos, "cannot-compare", "Values of this type cannot be compared.",
                         case_count(l) ? "Use a `switch`." : "Compare their parts.", none, type_name(l));
            return result;
        }
    }
    if (e->op == P_PLUS && (l == TY_STRING || r == TY_STRING)) {
        report_types(e->pos, "mixed-text", "Text can only be joined with text.",
                     "Convert the other value with `toString(...)`.", type_name(l), type_name(r));
        return TY_STRING;
    }
    report_types(e->pos, "wrong-operands", "This operator does not work on these values.", NULL,
                 type_name(l), type_name(r));
    return result;
}

static int check_struct(Checker *c, Expr *e, int want) {
    if (str_is(e->text, "Map")) {
        if (e->items)
            report(e->pos, "bad-map", "A map starts empty.", "Write `Map {}`, and then use `put`.", none);
        if (type_info(want).kind == TY_MAP) return want;
        if (want) report_types(e->pos, "type-mismatch", "This value has the wrong type.", NULL, type_name(want),
                               (Str){"Map", 3});
        else report(e->pos, "needs-type", "The types of this map are not known here.",
                    "Put it in a variable first: `mut Map<String, int> m = Map {};`.", none);
        return 0;
    }
    Decl *d = find_decl(c->program, D_STRUCT, e->text);
    if (!d) {
        report(e->pos, "unknown-type", "There is no struct with this name.", "Declare it, or check the spelling.",
               e->text);
        for (Item *i = e->items; i; i = i->next) check_value(c, i->value, 0);
        return 0;
    }
    for (Item *i = e->items; i; i = i->next) {
        Param *f = d->params;
        while (f && !same(f->name, i->name)) f = f->next;
        if (!f) report_related(i->pos, "unknown-field", "This struct has no field with this name.", NULL,
                               i->name, d->pos);
        check_value(c, i->value, f ? f->type->id : 0);
    }
    for (Param *f = d->params; f; f = f->next) {
        Item *i = e->items;
        while (i && !same(f->name, i->name)) i = i->next;
        if (!i) {
            report_related(e->pos, "missing-field", "Every field of a struct needs a value.", NULL, f->name,
                           f->pos);
            break;
        }
    }
    return make_type(TY_STRUCT, d, 0, 0);
}

static int check_case(Checker *c, Expr *e, int want) {
    int type = 0;
    TypeInfo w = type_info(want);
    bool some = str_is(e->text, "Some"), ok = str_is(e->text, "Ok"), fail = str_is(e->text, "Fail");
    if (!e->owner.n && (some || ok || fail || str_is(e->text, "None"))) {
        TypeKind kind = ok || fail ? TY_RESULT : TY_OPTION;
        if (w.kind == kind) {
            type = want;
        } else if ((some || ok) && e->items && !e->items->next) {
            int a = check_value(c, e->items->value, 0);
            return a ? make_type(kind, NULL, a, 0) : 0;
        } else {
            if (want) report_types(e->pos, "type-mismatch", "This value has the wrong type.", NULL,
                                   type_name(want), e->text);
            else report(e->pos, "needs-type", "The type of this value is not known here.",
                        "Put it in a variable first, such as `Option<int> x = None;`.", e->text);
            for (Item *i = e->items; i; i = i->next) check_value(c, i->value, 0);
            return 0;
        }
    } else {
        Decl *d = e->owner.n ? find_decl(c->program, D_ENUM, e->owner) : NULL;
        if (!d) {
            if (e->owner.n)
                report(e->pos, "unknown-type", "There is no enum with this name.", "Check the spelling.",
                       e->owner);
            else report(e->pos, "bad-case", "A case is written with the name of its enum.",
                        "Write `Payment.Card(...)`.", e->text);
            for (Item *i = e->items; i; i = i->next) check_value(c, i->value, 0);
            return 0;
        }
        type = make_type(TY_ENUM, d, 0, 0);
    }
    int which = find_case(type, e->text), n = 0;
    if (which < 0)
        report_types(e->pos, "unknown-case", "This enum has no case with this name.", NULL, type_name(type),
                     e->text);
    int size = which < 0 ? 0 : case_size(type, which);
    for (Item *i = e->items; i; i = i->next, n++)
        check_value(c, i->value, n < size ? case_value(type, which, n) : 0);
    if (which >= 0 && n != size)
        report(e->pos, "wrong-value-count", "This case carries another number of values.", NULL, e->text);
    return type;
}

// ---- Calls ----

// An argument that a function borrows. It stays lent until the call.
static int check_lent(Checker *c, Item *a, int want, Mark mark, int call) {
    if (!is_place(a->value)) return look(c, a->value, want);
    int type = check_place(c, a->value, false);
    if (type && a->mark == mark) {
        use(c, a->value, mark == BORROW_REF ? LEND_READ : LEND_CHANGE, call);
        lend(c, a->value, mark == BORROW_REF ? LOAN_READ : LOAN_ARGUMENT, call);
    }
    if (type && want && type != want) mismatch(a->value->pos, want, type);
    return type;
}

// An argument that is only looked at: text is lent with `ref`, and numbers are written without it.
static int check_seen(Checker *c, Item *a, int want, int call) {
    if (!is_place(a->value)) return look(c, a->value, want);
    int type = check_place(c, a->value, false);
    if (!type) return 0;
    if (is_copied(type)) {
        if (a->mark != BORROW_NONE)
            report(a->pos, "ref-not-needed", "Numbers and booleans are read without a mark.",
                   "Remove the `ref`.", none);
        use(c, a->value, READ, 0);
        fit(a->value, want);
        return value_type(a->value);
    }
    if (a->mark == BORROW_NONE)
        report(a->pos, "missing-mark", "This function borrows its argument to read it.",
               "Write `ref` before it.", none);
    a->mark = a->mark == BORROW_NONE ? BORROW_REF : a->mark;
    return check_lent(c, a, want, BORROW_REF, call);
}

static void wrong_argument(Item *a, const char *wanted, int found) {
    if (found)
        report_types(a->value->pos, "type-mismatch", "This function does not work on values of this type.",
                     NULL, (Str){wanted, (int)strlen(wanted)}, type_name(found));
}

static int check_builtin(Checker *c, Expr *e, int call) {
    Item *a = e->items, *b = a ? a->next : NULL, *d = b ? b->next : NULL;
    Str f = e->text;
#define IS(name) str_is(f, name)
    if (IS("readInput")) return make_type(TY_RESULT, NULL, TY_STRING, 0);
    if (IS("readBytes")) return make_type(TY_RESULT, NULL, make_type(TY_LIST, NULL, TY_BYTE, 0), 0);

    if (IS("print") || IS("toString")) {
        int t = IS("print") ? check_seen(c, a, 0, call) : check_value(c, a->value, 0);
        if (!is_copied(t) && !(IS("print") && t == TY_STRING))
            wrong_argument(a, IS("print") ? "a number, a boolean or a String" : "a number or a boolean", t);
        return IS("print") ? TY_VOID : TY_STRING;
    }
    if (IS("toInt") || IS("toLong") || IS("toDouble") || IS("toByte")) {
        int t = check_value(c, a->value, 0);
        if (!is_number(t)) wrong_argument(a, "a number", t);
        return IS("toInt") ? TY_INT : IS("toLong") ? TY_LONG : IS("toDouble") ? TY_DOUBLE : TY_BYTE;
    }
    if (IS("copy")) return check_lent(c, a, 0, BORROW_REF, call);
    if (IS("stop")) {
        check_lent(c, a, TY_STRING, BORROW_REF, call);
        return TY_VOID;
    }

    if (IS("add") || IS("insert") || IS("removeLast") || IS("removeAt") || IS("swap")) {
        int t = check_lent(c, a, 0, BORROW_MUT_REF, call);
        if (type_info(t).kind != TY_LIST) {
            wrong_argument(a, "a list", t);
            t = 0;
        }
        int item = type_info(t).a;
        if (IS("add")) {
            check_value(c, b->value, item);
            return TY_VOID;
        }
        if (IS("removeLast")) return item ? make_type(TY_OPTION, NULL, item, 0) : 0;
        check_value(c, b->value, TY_INT);
        if (IS("removeAt")) return item;
        check_value(c, d->value, IS("swap") ? TY_INT : item);
        return TY_VOID;
    }
    if (IS("put") || IS("get") || IS("has") || IS("remove") || IS("keys")) {
        bool changes = IS("put") || IS("remove");
        int t = check_lent(c, a, 0, changes ? BORROW_MUT_REF : BORROW_REF, call);
        if (type_info(t).kind != TY_MAP) {
            wrong_argument(a, "a map", t);
            t = 0;
        }
        int key = type_info(t).a, value = type_info(t).b;
        if (IS("keys")) return key ? make_type(TY_LIST, NULL, key, 0) : 0;
        if (IS("put")) {
            check_value(c, b->value, key);
            check_value(c, d->value, value);
            return TY_VOID;
        }
        check_seen(c, b, key, call);
        return IS("has") ? TY_BOOLEAN : value ? make_type(TY_OPTION, NULL, value, 0) : 0;
    }
    if (IS("orElse") || IS("orStop") || IS("orFail")) {
        int t = check_value(c, a->value, 0);
        if (type_info(t).kind != TY_OPTION) {
            wrong_argument(a, "an Option", t);
            t = 0;
        }
        int inside = type_info(t).a;
        if (IS("orElse")) check_value(c, b->value, inside);
        else check_lent(c, b, TY_STRING, BORROW_REF, call);
        return IS("orFail") && inside ? make_type(TY_RESULT, NULL, inside, 0) : inside;
    }

    // The rest read text, and nothing else.
    int bytes = make_type(TY_LIST, NULL, TY_BYTE, 0), texts = make_type(TY_LIST, NULL, TY_STRING, 0);
    check_lent(c, a, IS("join") ? texts : IS("fromBytes") ? bytes : TY_STRING, BORROW_REF, call);
    if (IS("slice")) {
        check_value(c, b->value, TY_INT);
        check_value(c, d->value, TY_INT);
        return TY_STRING;
    }
    if (b) check_lent(c, b, TY_STRING, BORROW_REF, call);
    if (IS("countBytes") || IS("countChars")) return TY_INT;
    if (IS("split") || IS("chars")) return texts;
    if (IS("join") || IS("trim")) return TY_STRING;
    if (IS("find")) return make_type(TY_OPTION, NULL, TY_INT, 0);
    if (IS("toBytes")) return bytes;
    if (IS("fromBytes")) return make_type(TY_RESULT, NULL, TY_STRING, 0);
    return make_type(TY_RESULT, NULL, IS("parseInt") ? TY_INT : IS("parseLong") ? TY_LONG : TY_DOUBLE, 0);
#undef IS
}

static int check_call(Checker *c, Expr *e) {
    int loans = c->loan_count, call = ++c->calls, result = 0;
    Decl *f = find_decl(c->program, D_FUNCTION, e->text);
    if (e->bad) { // already reported: look at the arguments only for mistakes inside them
        for (Item *a = e->items; a; a = a->next)
            if (is_place(a->value)) check_place(c, a->value, false);
            else check_value(c, a->value, 0);
        result = f ? f->result->id : 0;
    } else if (f) {
        Item *a = e->items;
        for (Param *p = f->params; p; p = p->next, a = a->next) {
            if (p->mark == BORROW_REF || p->mark == BORROW_MUT_REF)
                check_lent(c, a, p->type->id, p->mark, call);
            else if (a->mark == BORROW_NONE || !is_place(a->value)) check_value(c, a->value, p->type->id);
            else check_place(c, a->value, false);
        }
        result = f->result->id;
        if (c->in_contract) {
            Todo *todo = alloc(sizeof(Todo));
            *todo = (Todo){c->todo, e, f};
            c->todo = todo;
        } else {
            Edge *edge = alloc(sizeof(Edge));
            *edge = (Edge){c->function->callees, f};
            c->function->callees = edge;
        }
    } else {
        if (str_is(e->text, "print") || str_is(e->text, "readInput") || str_is(e->text, "readBytes")) {
            if (c->in_contract)
                report(e->pos, "contract-changes", "A contract cannot print or read input.", NULL, e->text);
            c->function->acts = true;
        }
        result = check_builtin(c, e, call);
    }
    c->loan_count = loans;
    return result;
}

static int check_try(Checker *c, Expr *e) {
    int t = check_value(c, e->left, 0);
    if (c->in_contract) {
        report(e->pos, "bad-contract", "A contract cannot use `?`.", "Use `ensures case Ok(x) -> ...`.", none);
        return 0;
    }
    if (type_info(c->function->result->id).kind != TY_RESULT)
        report_related(e->pos, "bad-question", "`?` works only in a function that returns a `Result`.",
                       "Return a `Result`, or handle the failure with a `switch`.", none, c->function->pos);
    if (!t) return 0;
    if (type_info(t).kind != TY_RESULT) {
        report_types(e->pos, "bad-question", "`?` works only on a `Result`.",
                     type_info(t).kind == TY_OPTION ? "Write `orFail(option, \"message\")?`." : NULL,
                     (Str){"Result", 6}, type_name(t));
        return 0;
    }
    return type_info(t).a;
}

// Finds the type of `e` and stores it. `take` says whether the value is given away or only looked at.
static int check_expr(Checker *c, Expr *e, int want, bool take) {
    int type = 0;
    Str digits;
    switch (e->kind) {
    case E_LITERAL:
        if (e->op == T_INT) {
            whole_literal(e, &digits);
            type = literal_fits(digits, TY_INT) ? TY_INT : TY_LONG;
            if (!literal_fits(digits, TY_LONG)) {
                report(e->pos, "bad-number", "This number does not fit in a `long`.", NULL, e->text);
                type = 0;
            }
        } else {
            type = e->op == T_DOUBLE ? TY_DOUBLE : e->op == T_TEXT ? TY_STRING : TY_BOOLEAN;
        }
        break;
    case E_NAME: case E_FIELD: case E_INDEX:
        type = check_place(c, e, false);
        if (!type) break;
        if (!is_place(e)) {
            if (take && !is_copied(type))
                report(e->pos, "move-part", "A field or an item cannot be given away by naming it.",
                       "Lend it with `ref`, or write `copy(ref ...)`.", none);
            break;
        }
        if (!take || is_copied(type)) {
            use(c, e, READ, 0);
        } else if (e->kind != E_NAME) {
            use(c, e, READ, 0);
            report(e->pos, "move-part", "A field or an item cannot be given away by naming it.",
                   "Lend it with `ref`, or write `copy(ref ...)`.", none);
        } else {
            Var *v = &c->vars[find_var(c, e->text)];
            if (v->borrowed)
                report_related(e->pos, "move-borrowed", "This value was only lent, so it cannot be given away.",
                               "Lend it on with `ref`, or write `copy(ref ...)`.", e->text, v->pos);
            else use(c, e, MOVE, 0);
        }
        break;
    case E_CALL: type = check_call(c, e); break;
    case E_STRUCT: type = check_struct(c, e, want); break;
    case E_CASE: type = check_case(c, e, want); break;
    case E_TRY: type = check_try(c, e); break;
    case E_BINARY: type = check_binary(c, e); break;
    case E_LIST: {
        TypeInfo w = type_info(want);
        int item = w.kind == TY_LIST ? w.a : 0;
        if (!e->items && !item) {
            if (want) report_types(e->pos, "type-mismatch", "This value has the wrong type.", NULL,
                                   type_name(want), (Str){"List", 4});
            else report(e->pos, "needs-type", "The type of this empty list is not known here.",
                        "Put it in a variable first: `List<int> a = [];`.", none);
        }
        for (Item *i = e->items; i; i = i->next) {
            int t = check_value(c, i->value, item);
            if (!item) item = t;
        }
        type = item ? make_type(TY_LIST, NULL, item, 0) : 0;
        break;
    }
    case E_UNARY:
        if (e->op == P_NOT) {
            check_value(c, e->left, TY_BOOLEAN);
            type = TY_BOOLEAN;
        } else if (whole_literal(e, &digits)) {
            e->left->type = type = literal_fits(digits, TY_INT) ? TY_INT : TY_LONG;
        } else {
            type = check_value(c, e->left, 0);
            if (type == TY_BYTE) type = e->left->to = TY_INT;
            if (type && !is_number(type)) {
                report_types(e->pos, "wrong-operands", "This operator does not work on this value.", NULL,
                             (Str){"a number", 8}, type_name(type));
                type = 0;
            }
        }
        break;
    }
    if (type == TY_VOID && want != TY_VOID) {
        report(e->pos, "no-value", "This function returns nothing, so there is no value to use.", NULL, e->text);
        type = 0;
    }
    return e->type = type;
}

// ---- Statements ----

static void check_assign(Checker *c, Stmt *s) {
    Expr *target = s->target;
    int type;
    type = check_place(c, target, true);
    if (target->kind == E_INDEX && type_info(target->left->type).kind == TY_MAP) {
        report(target->pos, "map-index", "A value is not stored in a map like this.",
               "Write `put(mut ref map, key, value);`.", none);
        type = 0;
    }
    if (!type) {
        check_value(c, s->value, 0);
        return;
    }
    int loans = c->loan_count;
    bool indexed = false;
    for (Expr *e = target; e->kind != E_NAME; e = e->left) indexed = indexed || e->kind == E_INDEX;
    // The new value may still read the target, but must not move or change what holds it.
    if (indexed || s->op != P_ASSIGN) lend(c, target, LOAN_ARGUMENT, 0);
    if (s->op == P_PLUSEQ && type == TY_STRING) {
        look(c, s->value, TY_STRING);
    } else if (s->op == P_ASSIGN) {
        check_value(c, s->value, type);
    } else {
        check_value(c, s->value, is_number(type) ? type : 0);
        if (!is_number(type))
            report_types(target->pos, "wrong-operands", "This operator does not work on this value.", NULL,
                         (Str){"a number", 8}, type_name(type));
    }
    c->loan_count = loans;
    if (s->op == P_ASSIGN && target->kind == E_NAME) { // a variable that was moved gets a new value
        Var *v = &c->vars[find_var(c, target->text)];
        v->moved = (Pos){0, 0};
    }
    use(c, target, CHANGE, 0);
}

static void check_bindings(Checker *c, Arm *a, int type, int which, Mark mark) {
    int n = 0, size = case_size(type, which);
    for (Name *b = a->names; b; b = b->next, n++)
        declare(c, b->text, b->pos, n < size ? case_value(type, which, n) : 0, mark == BORROW_MUT_REF,
                mark != BORROW_NONE);
    if (n != size)
        report(a->pos, "wrong-value-count", "This case carries another number of values.",
               "Give each value a name.", a->text);
}

static void check_enum_arms(Stmt *s, int type) {
    int n = case_count(type);
    bool good = true;
    for (Arm *a = s->arms; a; a = a->next) {
        if (a->kind != ARM_CASE) {
            good = false;
            report_types(a->pos, "bad-pattern", "A `switch` on an enum lists its cases.", NULL, type_name(type),
                         a->text);
            continue;
        }
        if (find_case(type, a->text) < 0)
            report_types(a->pos, "unknown-case", "This enum has no case with this name.", NULL, type_name(type),
                         a->text);
        for (Arm *b = s->arms; b != a; b = b->next)
            if (same(b->text, a->text))
                report_related(a->pos, "repeated-case", "This case was already handled.", "Remove it.", a->text,
                               b->pos);
    }
    for (int i = 0; i < n && good; i++) {
        Arm *a = s->arms;
        while (a && !same(a->text, case_name(type, i))) a = a->next;
        if (a) continue;
        report(s->pos, "missing-case", "Every case of an enum must be listed.", "Add this case.",
               case_name(type, i));
        return;
    }
}

static void check_literal_arms(Stmt *s, int type) {
    for (Arm *a = s->arms; a; a = a->next) {
        if (a->kind == ARM_DEFAULT) continue;
        char *text = alloc((size_t)a->text.n + 2);
        text[0] = '-';
        memcpy(text + 1, a->text.p, (size_t)a->text.n);
        Str value = a->negative ? (Str){text, a->text.n + 1} : a->text;
        char first = a->text.p ? a->text.p[0] : 0;
        bool whole = first >= '0' && first <= '9', good;
        for (int i = 0; i < a->text.n; i++) whole = whole && a->text.p[i] != '.';
        if (a->kind == ARM_CASE) good = false;
        else if (type == TY_STRING) good = first == '"' && !a->negative;
        else if (type == TY_BOOLEAN) good = (first == 't' || first == 'f') && !a->negative;
        else good = whole && type != TY_DOUBLE;
        if (good && is_number(type)) {
            Str digits;
            Expr number = {.kind = E_LITERAL, .op = T_INT, .text = value};
            whole_literal(&number, &digits);
            good = literal_fits(digits, type);
        }
        if (!good)
            report_types(a->pos, "bad-pattern", "This `case` can never match the value.", NULL, type_name(type),
                         value);
        for (Arm *b = s->arms; b != a; b = b->next)
            if (b->kind == ARM_LITERAL && b->negative == a->negative && same(b->text, a->text))
                report_related(a->pos, "repeated-case", "This case was already handled.", "Remove it.", a->text,
                               b->pos);
    }
}

static void check_switch(Checker *c, Stmt *s) {
    Expr *e = s->value;
    bool place = is_place(e);
    bool on_map = false;
    int type;
    if (s->mark != BORROW_NONE && !place) {
        report(e->pos, "ref-not-needed", "This value has no name yet, so there is nothing to lend.",
               "Remove the mark.", none);
        type = check_value(c, e, 0);
    } else if (s->mark != BORROW_NONE) {
        type = check_place(c, e, true);
        on_map = e->kind == E_INDEX && type_info(e->left->type).kind == TY_MAP;
        if (type) use(c, on_map ? e->left : e, s->mark == BORROW_REF ? LEND_READ : LEND_CHANGE, 0);
        if (is_copied(type))
            report(e->pos, "ref-not-needed", "Numbers and booleans are read without a mark.",
                   "Remove the mark.", none);
    } else {
        type = check_value(c, e, 0);
    }
    bool cases = case_count(type) > 0;
    if (cases) check_enum_arms(s, type);
    else if (type == TY_STRING || type == TY_BOOLEAN || (is_number(type) && type != TY_DOUBLE)) check_literal_arms(s, type);
    else if (type)
        report_types(e->pos, "bad-switch", "A `switch` does not work on values of this type.",
                     "Use `if` and `else`.", none, type_name(type));

    State before = save(c), after = unreached(c);
    int loans = c->loan_count, vars = c->var_count;
    for (Arm *a = s->arms; a; a = a->next) {
        restore(c, before);
        int which = cases && a->kind == ARM_CASE ? find_case(type, a->text) : -1;
        // When a key is missing, nothing in the map is lent.
        if (s->mark != BORROW_NONE && !(on_map && which == 0))
            lend(c, on_map ? e->left : e, s->mark == BORROW_REF ? LOAN_READ : LOAN_CHANGE, 0);
        if (which >= 0) check_bindings(c, a, type, which, s->mark);
        else
            for (Name *b = a->names; b; b = b->next) declare(c, b->text, b->pos, 0, true, true);
        check_block(c, a->body);
        end_scope(c, vars);
        c->loan_count = loans;
        join(c, &after);
    }
    restore(c, after);
}

// Joins the ways around a loop. `skipped` is the state when its condition is false.
static void end_loop(Checker *c, Loop *loop, State entry, State skipped, bool endless) {
    join(c, &loop->again);
    if (loop->again.reached)
        for (int i = 0; i < entry.n; i++)
            if (loop->again.moved[i].line && !entry.moved[i].line)
                report(loop->again.moved[i], "moved-in-loop",
                       "The next round of the loop would use this again, but it was given away.",
                       "Lend it with `ref`, or give away a `copy(ref ...)`.", c->vars[i].name);
    c->loop = loop->outer;
    restore(c, skipped);
    if (endless) c->reached = false;
    join(c, &loop->leave);
    restore(c, loop->leave);
}

static void start_loop(Checker *c, Loop *loop) {
    *loop = (Loop){c->loop, unreached(c), unreached(c)};
    c->loop = loop;
}

static void check_while(Checker *c, Stmt *s) {
    Loop loop;
    start_loop(c, &loop);
    State entry = save(c);
    check_value(c, s->value, TY_BOOLEAN);
    State skipped = save(c);
    check_block(c, s->body);
    end_loop(c, &loop, entry, skipped, s->value->kind == E_LITERAL && s->value->op == K_TRUE);
}

static void check_count(Checker *c, Stmt *s) {
    int vars = c->var_count, type = resolve(c, s->type);
    check_value(c, s->value, type);
    declare(c, s->name, s->type->pos, type, false, false)->used = true;
    Loop loop;
    start_loop(c, &loop);
    State entry = save(c);
    check_value(c, s->condition, TY_BOOLEAN);
    State skipped = save(c);
    check_block(c, s->body);
    join(c, &loop.again); // the step comes after every `continue` too
    restore(c, loop.again);
    if (s->step) check_value(c, s->step, type);
    end_loop(c, &loop, entry, skipped, false);
    end_scope(c, vars);
}

static void check_each(Checker *c, Stmt *s) {
    Expr *e = s->value;
    int vars = c->var_count, loans = c->loan_count, item = resolve(c, s->type), list;
    bool place = is_place(e), lent = place && (s->mark != BORROW_NONE || is_copied(item));
    if (lent) {
        list = check_place(c, e, false);
        if (list) use(c, e, s->mark == BORROW_MUT_REF ? LEND_CHANGE : LEND_READ, 0);
        lend(c, e, s->mark == BORROW_MUT_REF ? LOAN_CHANGE : LOAN_READ, 0);
    } else if (s->mark == BORROW_REF || is_copied(item)) {
        list = look(c, e, 0);
    } else {
        if (s->mark == BORROW_MUT_REF)
            report(e->pos, "needs-variable", "This loop changes the items, so it needs a variable.",
                   "Put the list in a `mut` variable first.", none);
        list = check_value(c, e, item ? make_type(TY_LIST, NULL, item, 0) : 0);
    }
    if (list && type_info(list).kind != TY_LIST)
        report_types(e->pos, "not-a-list", "This kind of loop goes through a list.",
                     type_info(list).kind == TY_MAP ? "Go through `keys(ref map)`." : NULL, none, type_name(list));
    else if (list && item && type_info(list).a != item)
        report_types(s->type->pos, "type-mismatch", "The items of the list have another type.", NULL,
                     type_name(type_info(list).a), type_name(item));
    declare(c, s->name, s->type->pos, item, s->mark == BORROW_MUT_REF, s->mark != BORROW_NONE)->used = true;
    Loop loop;
    start_loop(c, &loop);
    State entry = save(c);
    entry.n = vars; // each round has its own item, which may be given away
    loop.again.n = vars;
    check_block(c, s->body);
    State skipped = entry;
    end_loop(c, &loop, entry, skipped, false);
    end_scope(c, vars);
    c->loan_count = loans;
}

static void check_return(Checker *c, Stmt *s) {
    int want = c->function->result->id;
    if (s->value && want == TY_VOID) {
        report_related(s->value->pos, "return-value", "This function returns nothing.",
                       "Write `return;`, or change the type that the function returns.", none, c->function->pos);
        check_value(c, s->value, 0);
    } else if (s->value) {
        check_value(c, s->value, want);
    } else if (want != TY_VOID) {
        report_types(s->pos, "return-value", "This function must return a value.",
                     type_info(want).kind == TY_RESULT && type_info(want).a == TY_VOID ? "Write `return Ok();`."
                                                                                       : NULL,
                     type_name(want), none);
    }
    c->reached = false;
}

static void check_statement(Checker *c, Stmt *s) {
    switch (s->kind) {
    case S_DECLARE: {
        int type = resolve(c, s->type);
        check_value(c, s->value, type);
        declare(c, s->name, s->type->pos, type, s->mark == MUT_ONLY, false);
        break;
    }
    case S_ASSIGN: check_assign(c, s); break;
    case S_EXPR: {
        Expr *e = s->value;
        if (e->kind != E_CALL && e->kind != E_TRY) {
            look(c, e, 0);
            report(e->pos, "unused-value", "This value is worked out, but nothing is done with it.",
                   "Store it in a variable, or remove it.", none);
            break;
        }
        int type = check_expr(c, e, TY_VOID, true);
        if (type_info(type).kind == TY_RESULT)
            report(e->pos, "unused-result", "This `Result` is ignored, so a failure would be lost.",
                   "Add `?`, or handle it with a `switch`.", none);
        if (e->kind == E_CALL && str_is(e->text, "stop") && !find_decl(c->program, D_FUNCTION, e->text))
            c->reached = false;
        break;
    }
    case S_IF: { // `else if` is a loop here, so that long chains do not nest
        State after = unreached(c);
        for (;; s = s->other) {
            check_value(c, s->value, TY_BOOLEAN);
            State skipped = save(c);
            check_block(c, s->body);
            join(c, &after);
            restore(c, skipped);
            if (!s->other || !s->other->chained) break;
        }
        check_block(c, s->other);
        join(c, &after);
        restore(c, after);
        break;
    }
    case S_WHILE: check_while(c, s); break;
    case S_COUNT: check_count(c, s); break;
    case S_EACH: check_each(c, s); break;
    case S_SWITCH: check_switch(c, s); break;
    case S_RETURN: check_return(c, s); break;
    case S_BREAK: case S_CONTINUE:
        join(c, s->kind == S_BREAK ? &c->loop->leave : &c->loop->again);
        c->reached = false;
        break;
    }
}

static void check_block(Checker *c, Stmt *s) {
    int vars = c->var_count;
    for (; s; s = s->next) check_statement(c, s);
    end_scope(c, vars);
}

// ---- Declarations ----

static void check_contract(Checker *c, Contract *k) {
    int vars = c->var_count, result = c->function->result->id;
    c->in_contract = true;
    if (k->ensures && result != TY_VOID)
        declare(c, (Str){"result", 6}, k->pos, result, false, true);
    if (k->only_case.n) {
        int which = case_count(result) ? find_case(result, k->only_case) : -1;
        Arm a = {.pos = k->pos, .text = k->only_case, .names = k->names};
        if (which >= 0) {
            check_bindings(c, &a, result, which, BORROW_REF);
        } else {
            report_types(k->pos, "unknown-case", "The function does not return a value with this case.", NULL,
                         type_name(result), k->only_case);
            for (Name *n = k->names; n; n = n->next) declare(c, n->text, n->pos, 0, false, true);
        }
    }
    check_value(c, k->value, TY_BOOLEAN);
    end_scope(c, vars);
    c->in_contract = false;
}

static void check_function(Checker *c, Decl *f) {
    c->function = f;
    c->var_count = c->loan_count = 0;
    c->loop = NULL;
    c->reached = true;
    for (Param *p = f->params; p; p = p->next)
        declare(c, p->name, p->pos, p->type->id, p->mark == MUT_ONLY || p->mark == BORROW_MUT_REF,
                p->mark == BORROW_REF || p->mark == BORROW_MUT_REF)->used = true;
    for (Contract *k = f->contracts; k; k = k->next)
        if (!k->ensures) check_contract(c, k);
    check_block(c, f->body);
    if (c->reached && f->result->id && f->result->id != TY_VOID)
        report_types(f->pos, "missing-return", "This function can end without returning a value.",
                     type_info(f->result->id).a == TY_VOID ? "End it with `return Ok();`."
                                                           : "Return a value on every path.",
                     type_name(f->result->id), none);
    // A promise cannot mention what the function may have given away by then.
    for (int i = 0; i < c->var_count; i++) c->vars[i].moved = c->vars[i].ever_moved;
    for (Contract *k = f->contracts; k; k = k->next)
        if (k->ensures) check_contract(c, k);
}

static void check_repeated(Param *first, const char *message) {
    for (Param *a = first; a; a = a->next)
        for (Param *b = first; b != a; b = b->next)
            if (same(a->name, b->name)) report_related(a->pos, "repeated-name", message, NULL, a->name, b->pos);
}

// Is there a `wanted` inside `from`, with nothing but structs in between?
static bool contains(Decl *from, Decl *wanted) {
    if (from->visited == wanted) return false;
    from->visited = wanted;
    for (Param *f = from->params; f; f = f->next) {
        TypeInfo t = type_info(f->type->id);
        if (t.kind == TY_STRUCT && (t.decl == wanted || contains(t.decl, wanted))) return true;
    }
    return false;
}

static void check_declarations(Checker *c) {
    for (Decl *d = c->program->decls; d; d = d->next) {
        for (Decl *o = c->program->decls; o != d; o = o->next)
            if ((o->kind == D_FUNCTION) == (d->kind == D_FUNCTION) && same(o->name, d->name)) {
                report_related(d->pos, "repeated-name", "This name is already declared.", "Choose another name.",
                               d->name, o->pos);
                break;
            }
        for (Param *p = d->params; p; p = p->next) resolve(c, p->type);
        if (d->result) resolve(c, d->result);
        if (d->kind == D_STRUCT) check_repeated(d->params, "This struct already has a field with this name.");
        for (EnumCase *k = d->cases; k; k = k->next) {
            for (Param *v = k->values; v; v = v->next) resolve(c, v->type);
            check_repeated(k->values, "This case already has a value with this name.");
            for (EnumCase *o = d->cases; o != k; o = o->next)
                if (same(o->name, k->name))
                    report_related(k->pos, "repeated-name", "This enum already has a case with this name.", NULL,
                                   k->name, o->pos);
        }
    }
    for (Decl *d = c->program->decls; d; d = d->next)
        if (d->kind == D_STRUCT && contains(d, d))
            report(d->pos, "infinite-struct", "This struct contains itself, so it would never end.",
                   "Put the inner one in an `Option` or a `List`.", d->name);
}

void check(Program *program, bool needs_main) {
    Checker c = {.program = program};
    make_type(TY_NONE, NULL, 0, 0);
    check_declarations(&c);
    for (Decl *d = program->decls; d; d = d->next)
        if (d->kind == D_FUNCTION) check_function(&c, d);
    if (needs_main && !find_decl(program, D_FUNCTION, (Str){"main", 4}))
        report((Pos){1, 1}, "no-main", "A program starts at `main`, but there is none.",
               "Add `void main() { ... }`.", none);

    // A function acts if anything that it calls does.
    for (bool changed = true; changed;) {
        changed = false;
        for (Decl *d = program->decls; d; d = d->next)
            for (Edge *e = d->callees; e && !d->acts; e = e->next)
                if (e->to->acts) d->acts = changed = true;
    }
    for (Todo *t = c.todo; t; t = t->next)
        if (t->to->acts)
            report_related(t->call->pos, "contract-changes", "A contract cannot print or read input.", NULL,
                           t->call->text, t->to->pos);
}
