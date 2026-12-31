// Compares each call with the declaration of the function it names.
#include "mote.h"

#include <string.h>

typedef enum { ANY = 100 } AnyMark; // the mark depends on a type, which is not known yet

typedef struct {
    const char *name;
    int count;
    int marks[3];
} Builtin;

enum { V = BORROW_NONE, R = BORROW_REF, M = BORROW_MUT_REF };

static const Builtin builtins[] = {
    {"print", 1, {ANY}},
    {"readInput", 0, {0}},
    {"add", 2, {M, V}},
    {"insert", 3, {M, V, V}},
    {"removeLast", 1, {M}},
    {"removeAt", 2, {M, V}},
    {"swap", 3, {M, V, V}},
    {"put", 3, {M, V, V}},
    {"get", 2, {R, ANY}},
    {"has", 2, {R, ANY}},
    {"remove", 2, {M, ANY}},
    {"keys", 1, {R}},
    {"countBytes", 1, {R}},
    {"countChars", 1, {R}},
    {"split", 2, {R, R}},
    {"join", 2, {R, R}},
    {"find", 2, {R, R}},
    {"slice", 3, {R, V, V}},
    {"chars", 1, {R}},
    {"toBytes", 1, {R}},
    {"fromBytes", 1, {R}},
    {"trim", 1, {R}},
    {"copy", 1, {R}},
    {"orElse", 2, {V, V}},
    {"orStop", 2, {V, R}},
    {"orFail", 2, {V, R}},
    {"stop", 1, {R}},
    {"toInt", 1, {V}},
    {"toLong", 1, {V}},
    {"toDouble", 1, {V}},
    {"toByte", 1, {V}},
    {"toString", 1, {V}},
    {"parseInt", 1, {R}},
    {"parseLong", 1, {R}},
    {"parseDouble", 1, {R}},
};

// A place is something with a name: a variable, or a field or item inside one.
static bool is_place(Expr *e) {
    while (e->kind == E_FIELD || e->kind == E_INDEX) e = e->left;
    return e->kind == E_NAME;
}

static void check_argument(Item *arg, int wanted, Pos declared, bool amp) {
    const char *code = NULL, *message = NULL, *fix = NULL;
    bool place = is_place(arg->value);
    if (arg->mark != BORROW_NONE && !place) {
        code = "ref-not-needed";
        message = "This value has no name yet, so it is lent without a mark.";
        fix = amp ? "Remove the `&`." : "Remove the `ref`.";
        if (wanted == BORROW_MUT_REF) {
            code = "needs-variable";
            message = "This function changes its argument, so it needs a variable.";
            fix = "Put the value in a `mut` variable first.";
        }
    } else if (wanted == ANY) {
        if (arg->mark != BORROW_MUT_REF) return;
        code = "wrong-mark";
        message = "This function only reads its argument.";
        fix = amp ? "Write `&` instead of `&mut`." : "Write `ref` instead of `mut ref`.";
    } else if (wanted == BORROW_MUT_REF && arg->mark != BORROW_MUT_REF) {
        code = place ? "missing-mark" : "needs-variable";
        message = "This function changes its argument.";
        fix = !place ? "Put the value in a `mut` variable first, and lend that."
              : amp  ? "Write `&mut` before it."
                     : "Write `mut ref` before it.";
    } else if (wanted == BORROW_REF && place && arg->mark == BORROW_NONE) {
        code = "missing-mark";
        message = "This function borrows its argument to read it.";
        fix = amp ? "Write `&` before it." : "Write `ref` before it.";
    } else if (wanted == BORROW_REF && arg->mark == BORROW_MUT_REF) {
        code = "wrong-mark";
        message = "This function only reads its argument.";
        fix = amp ? "Write `&` instead of `&mut`." : "Write `ref` instead of `mut ref`.";
    } else if (wanted == BORROW_NONE && arg->mark != BORROW_NONE) {
        code = "wrong-mark";
        message = "This function takes the value itself, and does not borrow it.";
        fix = amp ? "Remove the mark to give the value away, or pass `copy(&...)`."
                  : "Remove the mark to give the value away, or pass `copy(ref ...)`.";
    } else {
        return;
    }
    report_related(arg->pos, code, message, fix, (Str){0}, declared);
}

static void wrong_count(Expr *call, Pos declared) {
    report_related(call->pos, "wrong-argument-count",
                   "This call does not have the number of arguments that the function takes.", NULL,
                   call->text, declared);
}

void check_calls(Program *program, bool amp) {
    for (Call *c = program->calls; c; c = c->next) {
        Expr *call = c->expr;
        Item *a = call->items;

        Decl *f = program->decls; // a program may replace a built-in function, so look here first
        while (f && !(f->kind == D_FUNCTION && f->name.n == call->text.n &&
                      memcmp(f->name.p, call->text.p, (size_t)f->name.n) == 0))
            f = f->next;
        if (f) {
            Param *p = f->params;
            for (; p && a; p = p->next, a = a->next)
                check_argument(a, p->mark == MUT_ONLY ? BORROW_NONE : (int)p->mark, p->pos, amp);
            if (p || a) wrong_count(call, f->pos);
            continue;
        }

        const Builtin *b = NULL;
        for (size_t i = 0; i < sizeof builtins / sizeof *builtins; i++)
            if (str_is(call->text, builtins[i].name)) b = &builtins[i];
        if (!b) {
            report(call->pos, "unknown-function", "There is no function with this name.",
                   "Declare it, or use a built-in function.", call->text);
            continue;
        }
        int n = 0;
        for (; n < b->count && a; n++, a = a->next)
            check_argument(a, b->marks[n], (Pos){0, 0}, amp);
        if (n < b->count || a) wrong_count(call, (Pos){0, 0});
    }
}
