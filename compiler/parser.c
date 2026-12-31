// Turns tokens into a syntax tree, following the grammar in docs/SYNTAX.md.
//
// There are two kinds of error. `complain` records one and goes on, when the meaning is clear anyway.
// `fail` records one and jumps back to the start of the statement or declaration, which is then
// skipped, so that later mistakes are still found.
#include "mote.h"

#include <setjmp.h>
#include <string.h>

typedef struct {
    int nest;
    int loops;         // loops around this point in the function
    bool in_switch;    // a switch is nearer than any loop
    bool no_struct;    // in a contract, `Name {` starts the function's body
    Name *counters;    // counters of the loops around this point
} Context;

typedef struct {
    Token *start, *t;
    bool amp;
    jmp_buf *recover;
    Context cx;
    Call *calls;
} Parser;

// ---- Basics ----

static bool at(Parser *p, Kind k) { return p->t->kind == k; }
static Kind peek(Parser *p, int n) {
    for (int i = 0; i < n; i++)
        if (p->t[i].kind == T_EOF) return T_EOF;
    return p->t[n].kind;
}
static Token *take(Parser *p) { return at(p, T_EOF) ? p->t : p->t++; }
static bool accept(Parser *p, Kind k) {
    if (!at(p, k)) return false;
    take(p);
    return true;
}
static bool at_word(Parser *p, const char *word) { return at(p, T_NAME) && str_is(p->t->text, word); }

static void complain_at(Token *t, const char *code, const char *message, const char *fix) {
    report(t->pos, code, message, fix, t->text);
}
static void complain(Parser *p, const char *code, const char *message, const char *fix) {
    complain_at(p->t, code, message, fix);
}
static _Noreturn void fail(Parser *p, const char *code, const char *message, const char *fix) {
    complain(p, code, message, fix);
    longjmp(*p->recover, 1);
}

static void enter(Parser *p) {
    if (++p->cx.nest > MAX_NEST)
        fail(p, "too-deep", "This is nested too deeply.", "Split it into smaller functions.");
}
static void leave(Parser *p) { p->cx.nest--; }

static bool is_reserved(Kind k) { return k >= R_CLASS && k <= R_UNSAFE; }
static bool is_keyword(Kind k) { return k >= K_STRUCT && k <= K_ENSURES; }
static bool is_plain_type(Kind k) { return k >= K_INT && k <= K_BOOLEAN; }

// Fails with the Mote form of a habit from another language, if the current token is one.
static void fail_if_habit(Parser *p) {
    switch (p->t->kind) {
    case R_CLASS: case R_INTERFACE: case R_THIS:
        fail(p, "habit-class", "There are no classes, interfaces or `this`.",
             "Use a `struct` for the data and plain functions for the rest.");
    case R_STATIC: case R_PUBLIC: case R_PRIVATE:
        fail(p, "habit-modifier", "Functions and data have no `static`, `public` or `private`.",
             "Remove the word.");
    case R_NEW:
        fail(p, "habit-new", "There is no `new`.",
             "Write `Item { name: \"pen\", ... }`, `Map {}` or `[]`.");
    case R_NULL:
        fail(p, "habit-null", "There is no `null`.", "Use `None`, with a type such as `Option<int>`.");
    case R_TRY: case R_CATCH: case R_THROW:
        fail(p, "habit-exception", "There are no exceptions.",
             "Return a `Result`: `Fail(\"message\")`, or `?` to pass a failure on.");
    case R_VAR: case R_LET: case R_CONST:
        fail(p, "habit-var", "A variable is declared with its type.",
             "Write `int x = 5;`, or `mut int x = 5;` if it changes.");
    case R_FUNCTION: case R_FN:
        fail(p, "habit-function", "A function is declared with the type it returns.",
             "Write `int name(int x) { ... }`, outside any other function.");
    case R_IMPORT: case R_MODULE: case R_SPAWN: case R_JOIN: case R_UNSAFE:
        fail(p, "not-supported", "This word is reserved, but does nothing yet.", NULL);
    case P_EQ3: case P_NE3:
        fail(p, "habit-triple-equals", "There is no `===` or `!==`.", "Write `==` or `!=`.");
    case P_QQ:
        fail(p, "habit-unwrap", "There is no `??`.", "Write `orElse(option, value)`.");
    case P_COLON2:
        fail(p, "habit-path", "There is no `::`.", "Write `Payment.Card(...)`.");
    case P_FATARROW:
        fail(p, "habit-lambda", "There is no `=>`, and functions cannot be values.",
             "A `case` is written with `->`. Otherwise declare a function.");
    case P_DOTDOT:
        fail(p, "habit-range", "There are no ranges.", "Write `for (int i = 0; i < n; i++)`.");
    case P_AMP: case P_PIPE:
        fail(p, "bad-operator", "There are no bitwise operators yet.",
             "For conditions, write `&&` or `||`.");
    default: return;
    }
}

static Token *expect(Parser *p, Kind k, const char *message, const char *fix) {
    if (at(p, k)) return take(p);
    fail_if_habit(p);
    fail(p, "unexpected", message, fix);
}

// A missing `;` at the end of a line is clear enough to go on.
static void expect_semi(Parser *p) {
    if (accept(p, P_SEMI)) return;
    bool new_line = p->t > p->start && p->t[-1].pos.line < p->t->pos.line;
    if (new_line || at(p, P_RBRACE)) {
        Token *last = &p->t[-1];
        report(last->pos, "missing-semicolon", "A `;` is missing after this.", "Add `;`.",
               last->text);
        return;
    }
    if (at_word(p, "as"))
        fail(p, "habit-cast", "There is no `as`.", "Write `toInt(x)`, `toLong(x)` or similar.");
    if (at(p, P_COMMA))
        fail(p, "one-variable", "Each statement declares or changes one variable.",
             "Write a separate statement for each.");
    if (at(p, P_ASSIGN))
        fail(p, "assignment-in-expression", "An assignment is a statement, not a value.",
             "Write it as its own statement, or use `==` to compare.");
    expect(p, P_SEMI, "A `;` was expected here.", NULL);
}

static void expect_close_paren(Parser *p) {
    if (at(p, P_ASSIGN))
        fail(p, "assignment-in-expression", "An assignment is a statement, not a value.",
             "Use `==` to compare.");
    if (at_word(p, "as"))
        fail(p, "habit-cast", "There is no `as`.", "Write `toInt(x)`, `toLong(x)` or similar.");
    expect(p, P_RPAREN, "A `)` was expected here.", NULL);
}

static Token *expect_name(Parser *p, const char *what) {
    if (at(p, T_NAME)) return take(p);
    if (at(p, T_TYPENAME)) {
        complain(p, "name-capital", "Names of functions, variables and fields start with a small letter.",
                 "Write it with a small first letter.");
        return take(p);
    }
    if (is_keyword(p->t->kind) || is_reserved(p->t->kind))
        fail(p, "reserved-name", "This word belongs to the language and cannot be a name.",
             "Choose another name.");
    fail(p, "unexpected", what, NULL);
}

static bool is_builtin_type(Str s) {
    return str_is(s, "String") || str_is(s, "List") || str_is(s, "Map") || str_is(s, "Option") ||
           str_is(s, "Result");
}
static bool is_builtin_case(Str s) {
    return str_is(s, "Some") || str_is(s, "None") || str_is(s, "Ok") || str_is(s, "Fail");
}

static Token *expect_type_name(Parser *p) {
    if (at(p, T_NAME)) {
        complain(p, "name-small", "Names of types and cases start with a capital letter.",
                 "Write it with a capital first letter.");
        return take(p);
    }
    Token *t = expect(p, T_TYPENAME, "A name starting with a capital letter was expected here.", NULL);
    if (is_builtin_type(t->text) || is_builtin_case(t->text))
        complain_at(t, "reserved-name", "This name is built in and cannot be declared again.",
                    "Choose another name.");
    return t;
}

// ---- Borrow marks ----

static Mark parse_mark(Parser *p) {
    Token *first = p->t;
    bool mut = accept(p, K_MUT);
    bool ref = at(p, K_REF), amp = at(p, P_AMP);
    if (!ref && !amp) return mut ? MUT_ONLY : BORROW_NONE;
    take(p);
    bool mut_after = !mut && accept(p, K_MUT);
    // Correct: `ref`, `mut ref` in one spelling, and `&`, `&mut` in the other.
    if (ref == p->amp || (mut && amp) || (mut_after && ref))
        complain_at(first, "borrow-spelling", "A borrow is not written like this.",
                    p->amp ? "Write `&` to read, or `&mut` to change."
                           : "Write `ref` to read, or `mut ref` to change.");
    return mut || mut_after ? BORROW_MUT_REF : BORROW_REF;
}

// ---- Types ----

typedef struct {
    const char *word;
    Kind kind;
    const char *mote, *fix;
} WrongType;

static const WrongType wrong_types[] = {
    {"string", T_TYPENAME, "String", "Write `String`."},
    {"str", T_TYPENAME, "String", "Write `String`."},
    {"char", T_TYPENAME, "String", "Write `String`: one character is also text."},
    {"bool", K_BOOLEAN, "boolean", "Write `boolean`."},
    {"float", K_DOUBLE, "double", "Write `double`."},
    {"number", K_DOUBLE, "double", "Write `int`, `long` or `double`."},
    {"i32", K_INT, "int", "Write `int`."},
    {"i64", K_LONG, "long", "Write `long`."},
    {"f64", K_DOUBLE, "double", "Write `double`."},
    {"u8", K_BYTE, "byte", "Write `byte`."},
    {"usize", K_INT, "int", "Write `int`."},
    {"short", K_INT, "int", "Write `int`."},
    {"Integer", K_INT, "int", "Write `int`."},
    {"Long", K_LONG, "long", "Write `long`."},
    {"Double", K_DOUBLE, "double", "Write `double`."},
    {"Boolean", K_BOOLEAN, "boolean", "Write `boolean`."},
    {"Byte", K_BYTE, "byte", "Write `byte`."},
    {"Vec", T_TYPENAME, "List", "Write `List`."},
    {"Array", T_TYPENAME, "List", "Write `List`."},
    {"ArrayList", T_TYPENAME, "List", "Write `List`."},
    {"HashMap", T_TYPENAME, "Map", "Write `Map`."},
    {"LinkedHashMap", T_TYPENAME, "Map", "Write `Map`."},
    {"Optional", T_TYPENAME, "Option", "Write `Option`."},
};

static const WrongType *wrong_type(Token *t) {
    if (t->kind == T_NAME || t->kind == T_TYPENAME)
        for (size_t i = 0; i < sizeof wrong_types / sizeof *wrong_types; i++)
            if (str_is(t->text, wrong_types[i].word)) return &wrong_types[i];
    return NULL;
}

static Type *parse_type(Parser *p, bool void_allowed) {
    enter(p);
    Type *type = alloc(sizeof(Type));
    type->pos = p->t->pos;
    type->kind = p->t->kind;
    type->name = p->t->text;
    const WrongType *wrong = wrong_type(p->t);
    if (is_plain_type(type->kind)) {
        take(p);
    } else if (at(p, K_VOID)) {
        if (!void_allowed)
            fail(p, "bad-void", "`void` is only for functions that return nothing, and `Result<void>`.",
                 NULL);
        take(p);
    } else if (wrong && !(str_is(p->t->text, "Array") && peek(p, 1) != P_LT)) {
        complain(p, "habit-type-name", "This type has another name in Mote.", wrong->fix);
        type->kind = wrong->kind;
        type->name = (Str){wrong->mote, (int)strlen(wrong->mote)};
        take(p);
    } else if (at(p, T_TYPENAME)) {
        take(p);
    } else {
        fail_if_habit(p);
        fail(p, "expected-type", "A type was expected here.",
             "The type comes before the name: `int count`.");
    }
    int wanted = 0;
    if (type->kind == T_TYPENAME) {
        if (str_is(type->name, "List") || str_is(type->name, "Option") || str_is(type->name, "Result"))
            wanted = 1;
        else if (str_is(type->name, "Map")) wanted = 2;
    }
    if (wanted == 0 && at(p, P_LT))
        fail(p, "bad-type-arguments", "This type does not take other types.",
             "Only `List`, `Map`, `Option` and `Result` do.");
    if (wanted > 0) {
        expect(p, P_LT, "This type needs the type of its values.", "For example: `List<int>`.");
        type->args[0] = parse_type(p, str_is(type->name, "Result"));
        if (wanted == 2) {
            expect(p, P_COMMA, "`Map` needs two types.", "For example: `Map<String, int>`.");
            type->args[1] = parse_type(p, false);
        }
        if (at(p, P_COMMA) && str_is(type->name, "Result"))
            fail(p, "habit-error-type", "`Result` has one type. A failure is always a message.",
                 "Write `Result<int>`.");
        expect(p, P_GT, "A `>` was expected here.", NULL);
    }
    if (at(p, P_LBRACKET))
        fail(p, "habit-array", "There are no arrays.", "Write `List<int>`.");
    leave(p);
    return type;
}

// Does a declaration such as `int x` or `List<int> x` start here?
static bool at_declaration(Parser *p) {
    Kind next = peek(p, 1);
    if (is_plain_type(p->t->kind)) return next != P_LPAREN;
    if (at(p, T_TYPENAME)) return next == T_NAME || next == P_LT || next == T_TYPENAME;
    return at(p, T_NAME) && (next == T_NAME || (next == T_TYPENAME) ||
                             (wrong_type(p->t) && next == P_LBRACKET));
}

// ---- Expressions ----

static Expr *parse_expr(Parser *p);

static Expr *make_expr(Parser *p, ExprKind kind, Token *t, Expr *left, Expr *right) {
    Expr *e = alloc(sizeof(Expr));
    e->kind = kind;
    e->op = t->kind;
    e->pos = t->pos;
    e->text = t->text;
    e->left = left;
    e->right = right;
    if (left) e->depth = left->depth + 1;
    if (right && right->depth >= e->depth) e->depth = right->depth + 1;
    if (e->depth > MAX_DEPTH)
        fail(p, "too-deep", "This expression has too many parts.", "Split it with variables.");
    return e;
}

static bool same(Str a, Str b) { return a.n == b.n && memcmp(a.p, b.p, (size_t)a.n) == 0; }

// `target` is about to be changed, which is an error if it is the counter of a loop around it.
static void check_counter(Parser *p, Expr *target) {
    if (target->kind != E_NAME) return;
    for (Name *n = p->cx.counters; n; n = n->next)
        if (same(n->text, target->text))
            report_related(target->pos, "counter-changed",
                           "Only the header of the loop can change its counter.",
                           "Use `while` if the counter must change in the body.", target->text,
                           n->pos);
}

// Reads items up to and including `close`. Marks are allowed only in a call.
static void parse_items(Parser *p, Expr *owner, Kind close, bool marks, bool named) {
    bool no_struct = p->cx.no_struct;
    p->cx.no_struct = false;
    Item **end = &owner->items;
    Name *names = NULL;
    while (!at(p, close)) {
        Item *item = alloc(sizeof(Item));
        item->pos = p->t->pos;
        if (named) {
            Token *name = expect_name(p, "The name of a field was expected here.");
            for (Name *n = names; n; n = n->next)
                if (same(n->text, name->text))
                    complain_at(name, "repeated-field", "This field already has a value.", NULL);
            Name *n = alloc(sizeof(Name));
            *n = (Name){names, name->pos, name->text};
            names = n;
            item->name = name->text;
            if (!at(p, P_COLON))
                fail(p, "unexpected", "A `:` and a value were expected after the field's name.",
                     "Write `name: value` for every field.");
            take(p);
        }
        Token *first = p->t;
        item->mark = parse_mark(p);
        if (item->mark == MUT_ONLY)
            fail(p, "borrow-spelling", "`mut` alone has no meaning here.",
                 p->amp ? "Write `&mut` to lend a variable to be changed."
                        : "Write `mut ref` to lend a variable to be changed.");
        if (!marks && item->mark != BORROW_NONE)
            complain_at(first, "stored-borrow", "A borrow cannot be stored.",
                        p->amp ? "Give the value away, or use `copy(&...)`."
                               : "Give the value away, or use `copy(ref ...)`.");
        item->value = parse_expr(p);
        if (item->value->depth >= owner->depth) owner->depth = item->value->depth + 1;
        *end = item;
        end = &item->next;
        if (item->mark == BORROW_MUT_REF) check_counter(p, item->value);
        if (at(p, close)) break;
        if (at(p, P_ASSIGN) || at(p, P_RPAREN)) expect_close_paren(p);
        expect(p, P_COMMA, "A `,` or the end of this list was expected here.", NULL);
        if (at(p, close))
            complain_at(p->t - 1, "trailing-comma", "There is no `,` after the last one.",
                        "Remove this `,`.");
    }
    take(p);
    p->cx.no_struct = no_struct;
}

static Expr *parse_call(Parser *p, Token *name) {
    Expr *e = make_expr(p, E_CALL, name, NULL, NULL);
    expect(p, P_LPAREN, "A `(` was expected here.", NULL);
    parse_items(p, e, P_RPAREN, true, false);
    Call *c = alloc(sizeof(Call));
    *c = (Call){p->calls, e};
    p->calls = c;
    return e;
}

static Expr *parse_type_name_expr(Parser *p) {
    Token *name = take(p);
    if (at(p, P_LT)) {
        if (is_builtin_type(name->text) || wrong_type(name))
            fail(p, "habit-type-arguments", "The types are written only in the declaration.",
                 "Write `Map {}`, or `[]` for a list.");
    }
    if (at(p, P_LBRACE) && !p->cx.no_struct) {
        take(p);
        Expr *e = make_expr(p, E_STRUCT, name, NULL, NULL);
        parse_items(p, e, P_RBRACE, false, true);
        return e;
    }
    Str owner = {0};
    if (at(p, P_DOT)) {
        take(p);
        if (at(p, T_NAME))
            fail(p, "habit-method", "A type has no functions of its own.",
                 "Call a plain function: `name(...)`.");
        owner = name->text;
        name = expect(p, T_TYPENAME, "The name of a case was expected here.", NULL);
    }
    Expr *e = make_expr(p, E_CASE, name, NULL, NULL);
    e->owner = owner;
    if (accept(p, P_LPAREN)) parse_items(p, e, P_RPAREN, false, false);
    return e;
}

static Expr *parse_primary(Parser *p) {
    Token *t = p->t;
    switch (t->kind) {
    case T_INT: case T_DOUBLE: case T_TEXT: case K_TRUE: case K_FALSE:
        return make_expr(p, E_LITERAL, take(p), NULL, NULL);
    case T_NAME:
        take(p);
        if (at(p, P_LPAREN)) return parse_call(p, t);
        if (at(p, P_FATARROW)) fail_if_habit(p);
        return make_expr(p, E_NAME, t, NULL, NULL);
    case T_TYPENAME: return parse_type_name_expr(p);
    case P_LBRACKET: {
        Expr *e = make_expr(p, E_LIST, take(p), NULL, NULL);
        parse_items(p, e, P_RBRACKET, false, false);
        return e;
    }
    case P_LPAREN: {
        take(p);
        if (is_plain_type(p->t->kind) && peek(p, 1) == P_RPAREN)
            fail(p, "habit-cast", "A conversion is a function.",
                 "Write `toInt(x)`, `toLong(x)`, `toDouble(x)` or `toByte(x)`.");
        bool no_struct = p->cx.no_struct;
        p->cx.no_struct = false;
        Expr *e = parse_expr(p);
        p->cx.no_struct = no_struct;
        expect_close_paren(p);
        return e;
    }
    case K_INT: case K_LONG: case K_DOUBLE: case K_BYTE: case K_BOOLEAN:
        fail(p, "habit-cast", "A type is not a value.",
             "To convert, write `toInt(x)`, `toLong(x)`, `toDouble(x)` or `toByte(x)`.");
    case K_SWITCH: case K_IF:
        fail(p, "statement-as-value", "`if` and `switch` are statements, not values.",
             "Give a variable its value in each branch, or `return` from each.");
    case K_REF: case K_MUT:
        fail(p, "stored-borrow", "A borrow exists only in a call, a loop or a `switch`.",
             p->amp ? "Use the value directly, or `copy(&...)`."
                    : "Use the value directly, or `copy(ref ...)`.");
    case P_INC: case P_DEC:
        fail(p, "habit-increment", "`++` and `--` are allowed only in the header of a counting loop.",
             "Write `x += 1;` as its own statement.");
    case P_AMP:
        fail(p, "stored-borrow", "A borrow exists only in a call, a loop or a `switch`.",
             p->amp ? "Use the value directly, or `copy(&...)`."
                    : "Use the value directly, or `copy(ref ...)`.");
    case P_STAR:
        fail(p, "habit-dereference", "A borrowed value is used like any other.", "Remove the `*`.");
    default:
        fail_if_habit(p);
        fail(p, "unexpected", "A value was expected here.", NULL);
    }
}

static bool starts_ternary(Kind k) {
    return k == T_NAME || k == T_TYPENAME || k == T_INT || k == T_DOUBLE || k == T_TEXT ||
           k == K_TRUE || k == K_FALSE || k == P_LPAREN;
}

static Expr *parse_postfix(Parser *p) {
    Expr *e = parse_primary(p);
    for (;;) {
        if (at(p, P_DOT)) {
            take(p);
            Token *name = expect_name(p, "The name of a field was expected here.");
            if (at(p, P_LPAREN)) {
                complain_at(name, "habit-method", "There are no methods. A dot only reads a field.",
                            p->amp ? "Call a function: `add(&mut items, x)`, not `items.add(x)`."
                                   : "Call a function: `add(mut ref items, x)`, not `items.add(x)`.");
                take(p);
                Expr *call = make_expr(p, E_CALL, name, e, NULL);
                parse_items(p, call, P_RPAREN, true, false);
                e = call; // not added to p->calls, because it is already wrong
            } else {
                e = make_expr(p, E_FIELD, name, e, NULL);
            }
        } else if (at(p, P_LBRACKET)) {
            Token *t = take(p);
            bool no_struct = p->cx.no_struct;
            p->cx.no_struct = false;
            Expr *index = parse_expr(p);
            p->cx.no_struct = no_struct;
            expect(p, P_RBRACKET, "A `]` was expected here.", "For part of a text, use `slice`.");
            e = make_expr(p, E_INDEX, t, e, index);
        } else if (at(p, P_QUESTION)) {
            if (starts_ternary(peek(p, 1)))
                fail(p, "habit-ternary", "There is no `a ? b : c`.", "Use `if` and `else`.");
            e = make_expr(p, E_TRY, take(p), e, NULL);
        } else if (at(p, P_NOT)) {
            fail(p, "habit-unwrap", "There is no `!` after a value.",
                 "Write `orStop(option, \"why it must exist\")`.");
        } else if (at(p, P_INC) || at(p, P_DEC)) {
            complain(p, "habit-increment",
                     "`++` and `--` are allowed only in the header of a counting loop.",
                     "Write `x += 1;` as its own statement.");
            take(p);
        } else {
            return e;
        }
    }
}

static Expr *parse_unary(Parser *p) {
    if (!at(p, P_MINUS) && !at(p, P_NOT)) return parse_postfix(p);
    enter(p);
    Token *t = take(p);
    Expr *e = make_expr(p, E_UNARY, t, parse_unary(p), NULL);
    leave(p);
    return e;
}

// From loosest to tightest. Only comparisons cannot be chained.
static int level_of(Kind k) {
    switch (k) {
    case P_OROR: return 0;
    case P_ANDAND: return 1;
    case P_EQ: case P_NE: case P_LT: case P_LE: case P_GT: case P_GE: return 2;
    case P_PLUS: case P_MINUS: return 3;
    case P_STAR: case P_SLASH: case P_PERCENT: return 4;
    default: return -1;
    }
}

static Expr *parse_level(Parser *p, int level) {
    if (level == 5) return parse_unary(p);
    Expr *e = parse_level(p, level + 1);
    while (level_of(p->t->kind) == level) {
        Token *op = take(p);
        e = make_expr(p, E_BINARY, op, e, parse_level(p, level + 1));
        if (level == 2 && level_of(p->t->kind) == 2)
            fail(p, "chained-comparison", "Comparisons cannot be chained.",
                 "Write `a < b && b < c`.");
    }
    return e;
}

static Expr *parse_expr(Parser *p) {
    enter(p);
    Expr *e = parse_level(p, 0);
    if (at(p, P_EQ3) || at(p, P_NE3) || at(p, P_QQ) || at(p, P_AMP) || at(p, P_PIPE))
        fail_if_habit(p);
    leave(p);
    return e;
}

// ---- Statements ----

static Stmt *parse_block(Parser *p);

static Stmt *new_stmt(StmtKind kind, Pos pos) {
    Stmt *s = alloc(sizeof(Stmt));
    s->kind = kind;
    s->pos = pos;
    return s;
}

static Stmt *parse_body(Parser *p) {
    if (!at(p, P_LBRACE))
        fail(p, "missing-braces", "A block always has braces, even for one line.",
             "Write `{ ... }` around it.");
    return parse_block(p);
}

static Expr *parse_condition(Parser *p) {
    expect(p, P_LPAREN, "A condition is written in parentheses.", "Write `if (count > 0) { ... }`.");
    Expr *e = parse_expr(p);
    expect_close_paren(p);
    return e;
}

static Stmt *parse_if(Parser *p) {
    Stmt *first = NULL, **end = &first;
    for (;;) { // a loop, so that a long chain of `else if` does not nest
        Stmt *s = new_stmt(S_IF, take(p)->pos);
        s->value = parse_condition(p);
        s->body = parse_body(p);
        *end = s;
        if (!accept(p, K_ELSE)) return first;
        if (!at(p, K_IF)) {
            s->other = parse_body(p);
            return first;
        }
        end = &s->other;
    }
}

static Stmt *parse_loop_body(Parser *p) {
    bool in_switch = p->cx.in_switch;
    p->cx.in_switch = false;
    p->cx.loops++;
    Stmt *body = parse_body(p);
    p->cx.loops--;
    p->cx.in_switch = in_switch;
    return body;
}

static void parse_step(Parser *p, Stmt *s) {
    static const char *const fix = "Write `i++`, `i--`, `i += 2` or `i -= 2`.";
    if (at(p, P_INC) || at(p, P_DEC))
        fail(p, "bad-step", "`++` and `--` come after the counter.", fix);
    Token *name = expect(p, T_NAME, "The change to the counter was expected here.", fix);
    if (!same(name->text, s->name))
        complain_at(name, "bad-step", "The last part of the header must change the loop's counter.",
                    fix);
    s->op = p->t->kind;
    if (accept(p, P_INC)) {
        s->op = P_PLUSEQ;
    } else if (accept(p, P_DEC)) {
        s->op = P_MINUSEQ;
    } else if (accept(p, P_PLUSEQ) || accept(p, P_MINUSEQ)) {
        s->step = parse_expr(p);
    } else {
        fail(p, "bad-step", "The counter cannot be changed like this.", fix);
    }
}

static Stmt *parse_for(Parser *p) {
    static const char *const forms =
        "Write `for (int i = 0; i < n; i++)`, or `for (int x : list)` to go through a list.";
    Stmt *s = new_stmt(S_EACH, take(p)->pos);
    if (!at(p, P_LPAREN)) fail(p, "bad-for", "This is not one of the two kinds of `for`.", forms);
    take(p);
    if (at(p, P_SEMI))
        fail(p, "bad-for", "All three parts of a counting loop are required.",
             "For a loop without an end, write `while (true)`.");
    Token *first = p->t;
    s->mark = parse_mark(p);
    if (at(p, R_LET) || at(p, R_VAR) || at(p, R_CONST)) {
        complain(p, "habit-var", "A variable is declared with its type.", forms);
        take(p);
        if (at(p, T_NAME)) { // `let i = 0`: go on as if the type were there
            s->type = alloc(sizeof(Type));
            s->type->kind = K_INT;
            s->type->pos = p->t->pos;
        }
    }
    if (!s->type) {
        if (at(p, T_NAME) && peek(p, 1) != T_NAME)
            fail(p, "bad-for", "The variable of a loop is declared with its type.", forms);
        s->type = parse_type(p, false);
    }
    Token *name = expect_name(p, "The name of the loop's variable was expected here.");
    s->name = name->text;

    if (accept(p, P_COLON)) {
        if (at(p, K_REF) || at(p, K_MUT) || at(p, P_AMP)) {
            complain(p, "bad-for", "The mark goes before the item, not before the list.",
                     p->amp ? "Write `for (&Item item : items)`."
                            : "Write `for (ref Item item : items)`.");
            parse_mark(p);
        }
        if (s->mark == MUT_ONLY)
            complain_at(first, "borrow-spelling", "`mut` alone has no meaning here.",
                        p->amp ? "Write `&mut` to change the items."
                               : "Write `mut ref` to change the items.");
        s->value = parse_expr(p);
        if (at(p, P_DOTDOT)) fail_if_habit(p);
        expect_close_paren(p);
        s->body = parse_loop_body(p);
        return s;
    }
    if (at_word(p, "of") || at_word(p, "in"))
        fail(p, "bad-for", "A loop through a list is written with `:`.", forms);
    if (!at(p, P_ASSIGN)) fail(p, "bad-for", "This is not one of the two kinds of `for`.", forms);

    s->kind = S_COUNT;
    if (s->mark != BORROW_NONE)
        complain_at(first, "bad-counter", "The counter of a loop is written without a mark.",
                    "Write `for (int i = 0; i < n; i++)`.");
    if (s->type->kind != K_INT && s->type->kind != K_LONG)
        report(s->type->pos, "bad-counter", "The counter of a loop is an `int` or a `long`.",
               "For other steps, use `while`.", s->type->name);
    s->mark = BORROW_NONE;
    take(p);
    s->value = parse_expr(p);
    expect(p, P_SEMI, "A `;` and the condition were expected here.", forms);
    if (at(p, P_SEMI))
        fail(p, "bad-for", "All three parts of a counting loop are required.",
             "For a loop without an end, write `while (true)`.");
    s->condition = parse_expr(p);
    expect(p, P_SEMI, "A `;` and the change to the counter were expected here.", forms);
    if (at(p, P_RPAREN))
        fail(p, "bad-for", "All three parts of a counting loop are required.", "Use `while` instead.");
    parse_step(p, s);
    expect_close_paren(p);

    Name *counter = alloc(sizeof(Name));
    *counter = (Name){p->cx.counters, name->pos, name->text};
    p->cx.counters = counter;
    s->body = parse_loop_body(p);
    p->cx.counters = counter->next;
    return s;
}

static Name *parse_bindings(Parser *p) {
    Name *first = NULL, **end = &first;
    if (!accept(p, P_LPAREN)) return NULL;
    do {
        if (at(p, K_REF) || at(p, K_MUT) || at(p, P_AMP) || at_declaration(p))
            fail(p, "bad-pattern", "Only names are written here, without types or marks.",
                 "Write `case Card(number) -> { ... }`. How the values are lent is decided by the "
                 "`switch`.");
        Token *t = expect_name(p, "A name for the value was expected here.");
        Name *n = alloc(sizeof(Name));
        *n = (Name){NULL, t->pos, t->text};
        *end = n;
        end = &n->next;
    } while (accept(p, P_COMMA));
    expect_close_paren(p);
    return first;
}

static Token *parse_case_name(Parser *p) {
    Token *name = take(p);
    if (at(p, P_DOT) || at(p, P_COLON2)) {
        complain_at(name, "bad-pattern", "A `case` names only the case, not its enum.",
                    "Write `case Card(number) -> { ... }`.");
        take(p);
        name = expect(p, T_TYPENAME, "The name of a case was expected here.", NULL);
    }
    return name;
}

static Arm *parse_arm(Parser *p) {
    Arm *a = alloc(sizeof(Arm));
    a->pos = p->t->pos;
    if (accept(p, K_DEFAULT)) {
        a->kind = ARM_DEFAULT;
    } else {
        expect(p, K_CASE, "A `case` was expected here.", "Write `case Name -> { ... }`.");
        if (at(p, T_TYPENAME)) {
            a->kind = ARM_CASE;
            a->text = parse_case_name(p)->text;
            a->names = parse_bindings(p);
        } else {
            a->kind = ARM_LITERAL;
            a->negative = accept(p, P_MINUS);
            if (!at(p, T_INT) && !at(p, T_DOUBLE) && !at(p, T_TEXT) && !at(p, K_TRUE) &&
                !at(p, K_FALSE))
                fail(p, "bad-pattern", "A `case` is followed by a case name or a plain value.", NULL);
            a->text = take(p)->text;
        }
    }
    if (at(p, P_COMMA) || at(p, P_PIPE))
        fail(p, "bad-pattern", "Each `case` handles one possibility.", "Write a separate `case`.");
    if (!at(p, P_ARROW))
        fail(p, "bad-arm", "A `->` was expected here.", "Write `case Name -> { ... }`.");
    take(p);
    if (!at(p, P_LBRACE))
        fail(p, "missing-braces", "A `case` always has braces, even for one line.",
             "Write `case Name -> { ... }`.");
    a->body = parse_block(p);
    if (accept(p, P_COMMA))
        complain_at(p->t - 1, "trailing-comma", "There is no `,` between cases.", "Remove this `,`.");
    return a;
}

static Stmt *parse_switch(Parser *p) {
    Stmt *s = new_stmt(S_SWITCH, p->t->pos);
    Token *word = take(p);
    expect(p, P_LPAREN, "A `(` was expected here.", "Write `switch (ref value) { ... }`.");
    s->mark = parse_mark(p);
    if (s->mark == MUT_ONLY)
        fail(p, "borrow-spelling", "`mut` alone has no meaning here.",
             p->amp ? "Write `&mut` to change the value." : "Write `mut ref` to change the value.");
    s->value = parse_expr(p);
    expect_close_paren(p);
    expect(p, P_LBRACE, "A `{` was expected here.", NULL);
    bool in_switch = p->cx.in_switch;
    p->cx.in_switch = true;
    Arm **end = &s->arms;
    bool plain = false, cases = false;
    Arm *other = NULL;
    while (!at(p, P_RBRACE)) {
        Arm *a = parse_arm(p);
        if (other)
            report(a->pos, "bad-default", "`default` must be the last one.", NULL, (Str){0});
        if (a->kind == ARM_LITERAL) plain = true;
        if (a->kind == ARM_CASE) cases = true;
        if (a->kind == ARM_DEFAULT) other = a;
        *end = a;
        end = &a->next;
    }
    take(p);
    p->cx.in_switch = in_switch;
    if (cases && other)
        report(other->pos, "bad-default", "A `switch` on an enum has no `default`.",
               "List every case instead.", (Str){0});
    if (cases && plain)
        complain_at(word, "bad-pattern", "A `switch` cannot mix case names and plain values.", NULL);
    if (plain && !cases && !other)
        complain_at(word, "bad-default", "A `switch` on a number or text must end with `default`.",
                    "Add `default -> { ... }`.");
    if (!s->arms) complain_at(word, "bad-arm", "This `switch` has no cases.", NULL);
    return s;
}

static bool is_assign(Kind k) {
    return k == P_ASSIGN || (k >= P_PLUSEQ && k <= P_PERCENTEQ);
}

static bool is_place(Expr *e) {
    while (e->kind == E_FIELD || e->kind == E_INDEX) e = e->left;
    return e->kind == E_NAME;
}

static Stmt *parse_declaration(Parser *p) {
    Stmt *s = new_stmt(S_DECLARE, p->t->pos);
    Token *first = p->t;
    s->mark = parse_mark(p);
    if (s->mark == BORROW_REF || s->mark == BORROW_MUT_REF) {
        p->t = first;
        fail(p, "stored-borrow", "A borrow cannot be stored in a variable.",
             "Use the value where it is, or make a copy.");
    }
    s->type = parse_type(p, false);
    s->name = expect_name(p, "The name of the variable was expected here.")->text;
    if (at(p, P_SEMI))
        fail(p, "no-starting-value", "A variable always has a starting value.",
             "Write `int count = 0;`.");
    if (at(p, P_LPAREN))
        fail(p, "nested-function", "A function cannot be declared inside another.",
             "Move it outside.");
    if (at(p, P_COMMA))
        fail(p, "one-variable", "Each statement declares or changes one variable.",
             "Write a separate statement for each.");
    expect(p, P_ASSIGN, "A `=` and a starting value were expected here.", NULL);
    s->value = parse_expr(p);
    expect_semi(p);
    return s;
}

static Stmt *parse_statement(Parser *p) {
    Token *t = p->t;
    switch (t->kind) {
    case K_IF: return parse_if(p);
    case K_FOR: return parse_for(p);
    case K_SWITCH: return parse_switch(p);
    case K_WHILE: {
        Stmt *s = new_stmt(S_WHILE, take(p)->pos);
        s->value = parse_condition(p);
        s->body = parse_loop_body(p);
        return s;
    }
    case K_RETURN: {
        Stmt *s = new_stmt(S_RETURN, take(p)->pos);
        if (!at(p, P_SEMI) && !at(p, P_RBRACE)) s->value = parse_expr(p);
        expect_semi(p);
        return s;
    }
    case K_BREAK: case K_CONTINUE:
        take(p);
        if (t->kind == K_BREAK && p->cx.in_switch)
            complain_at(t, "break-in-switch", "`break` cannot be used directly inside a `switch`.",
                        "Only one case runs, so remove it. To leave a loop around the `switch`, use "
                        "`return` or a `boolean` that the loop checks.");
        else if (p->cx.loops == 0)
            complain_at(t, "outside-loop", "This is only for use inside a loop.", NULL);
        expect_semi(p);
        return new_stmt(t->kind == K_BREAK ? S_BREAK : S_CONTINUE, t->pos);
    case K_ELSE: fail(p, "unexpected", "This `else` has no `if`.", NULL);
    case K_CASE: case K_DEFAULT:
        fail(p, "unexpected", "This is only for use directly inside a `switch`.", NULL);
    case K_VOID:
        fail(p, "nested-function", "A function cannot be declared inside another.",
             "Move it outside.");
    case K_STRUCT: case K_ENUM:
        fail(p, "nested-type", "Types are declared outside functions.", "Move it outside.");
    case P_LBRACE:
        fail(p, "loose-block", "A block belongs to an `if`, a loop, a `case` or a function.",
             "Remove the braces.");
    case P_SEMI: fail(p, "loose-semicolon", "There is no statement here.", "Remove this `;`.");
    default: break;
    }
    if (at(p, K_MUT) || at(p, K_REF) || at(p, P_AMP) || at_declaration(p))
        return parse_declaration(p);

    Stmt *s = new_stmt(S_EXPR, t->pos);
    s->value = parse_expr(p);
    if (is_assign(p->t->kind)) {
        if (!is_place(s->value))
            fail(p, "bad-assignment", "Only a variable, a field or an item can be assigned to.",
                 NULL);
        check_counter(p, s->value);
        s->kind = S_ASSIGN;
        s->op = take(p)->kind;
        s->target = s->value;
        s->value = parse_expr(p);
    }
    expect_semi(p);
    return s;
}

// After an error, moves past the statement or declaration that began at `from`.
static void skip_from(Parser *p, Token *from, bool inside_block) {
    Token *error = p->t;
    int depth = 0;
    for (p->t = from; !at(p, T_EOF); p->t++) {
        bool past = p->t >= error;
        if (at(p, P_LBRACE)) {
            depth++;
        } else if (at(p, P_RBRACE)) {
            if (depth == 0) {
                if (!inside_block) p->t++; // a stray brace
                return;
            }
            if (--depth == 0 && past) {
                Kind next = peek(p, 1);
                if (next == K_ELSE || next == P_SEMI || next == P_COMMA || next == P_RPAREN ||
                    next == P_DOT)
                    continue;
                p->t++;
                return;
            }
        } else if (at(p, P_SEMI) && depth == 0 && past) {
            // Inside `for (a; b; c)`, a `;` does not end the statement.
            int parens = 0;
            for (Token *t = from; t < p->t; t++)
                parens += t->kind == P_LPAREN ? 1 : t->kind == P_RPAREN ? -1 : 0;
            if (parens > 0 && from->kind == K_FOR) continue;
            p->t++;
            return;
        }
    }
}

static Stmt *parse_statement_or_skip(Parser *p) {
    jmp_buf *outer = p->recover;
    jmp_buf here;
    Context cx = p->cx;
    Token *from = p->t;
    if (setjmp(here)) {
        p->recover = outer;
        p->cx = cx;
        skip_from(p, from, true);
        return NULL;
    }
    p->recover = &here;
    Stmt *s = parse_statement(p);
    p->recover = outer;
    return s;
}

static Stmt *parse_block(Parser *p) {
    enter(p);
    Token *open = expect(p, P_LBRACE, "A `{` was expected here.", NULL);
    Stmt *first = NULL, **end = &first;
    while (!at(p, P_RBRACE)) {
        if (at(p, T_EOF)) {
            report_related(p->t->pos, "missing-brace", "The file ends before this block is closed.",
                           "Add the missing `}`.", (Str){0}, open->pos);
            leave(p);
            return first;
        }
        Stmt *s = parse_statement_or_skip(p);
        if (!s) continue;
        *end = s;
        end = &s->next;
    }
    take(p);
    leave(p);
    return first;
}

// ---- Declarations ----

static Param *parse_params(Parser *p) { // after the `(`, up to and including the `)`
    Param *first = NULL, **end = &first;
    if (accept(p, P_RPAREN)) return NULL;
    do {
        Param *param = alloc(sizeof(Param));
        param->pos = p->t->pos;
        param->mark = parse_mark(p);
        param->type = parse_type(p, false);
        param->name = expect_name(p, "A name was expected after the type.")->text;
        *end = param;
        end = &param->next;
    } while (accept(p, P_COMMA));
    expect_close_paren(p);
    return first;
}

static void parse_struct(Parser *p, Decl *d) {
    Param **end = &d->params;
    expect(p, P_LBRACE, "A `{` was expected here.", NULL);
    while (!accept(p, P_RBRACE)) {
        Param *field = alloc(sizeof(Param));
        Token *first = p->t;
        field->pos = first->pos;
        Mark mark = parse_mark(p);
        if (mark == MUT_ONLY)
            complain_at(first, "field-mark", "A field is written without `mut`.",
                        "Remove it. A field can change if the variable holding the struct is `mut`.");
        else if (mark != BORROW_NONE)
            complain_at(first, "stored-borrow", "A borrow cannot be stored in a struct.",
                        "Remove the mark, so that the struct owns the value.");
        field->type = parse_type(p, false);
        field->name = expect_name(p, "The name of the field was expected here.")->text;
        if (at(p, P_LPAREN))
            fail(p, "habit-class", "A struct holds only data.", "Move the function outside.");
        if (at(p, P_COMMA)) {
            complain(p, "missing-semicolon", "Each field of a struct ends with `;`.",
                     "Write `;` instead of `,`.");
            take(p);
        } else {
            expect_semi(p);
        }
        *end = field;
        end = &field->next;
    }
}

static void parse_enum(Parser *p, Decl *d) {
    EnumCase **end = &d->cases;
    expect(p, P_LBRACE, "A `{` was expected here.", NULL);
    do {
        if (d->cases && at(p, P_RBRACE)) break; // the last `,` is optional
        EnumCase *c = alloc(sizeof(EnumCase));
        Token *name = expect_type_name(p);
        c->pos = name->pos;
        c->name = name->text;
        if (accept(p, P_LPAREN)) {
            c->values = parse_params(p);
            if (!c->values)
                complain_at(name, "empty-case", "A case without data has no parentheses.",
                            "Remove the `()`.");
            for (Param *v = c->values; v; v = v->next)
                if (v->mark != BORROW_NONE)
                    report(v->pos, "stored-borrow", "A case owns its values, so they have no mark.",
                           "Remove the mark.", (Str){0});
        }
        *end = c;
        end = &c->next;
    } while (accept(p, P_COMMA));
    expect(p, P_RBRACE, "A `,` or `}` was expected here.", NULL);
}

static void parse_function(Parser *p, Decl *d) {
    if ((at(p, T_NAME) || at(p, T_TYPENAME)) && peek(p, 1) == P_LPAREN)
        fail(p, "no-return-type", "A function starts with the type it returns.",
             "Write `void` if it returns nothing.");
    d->result = parse_type(p, true);
    Token *name = expect_name(p, "The name of a function was expected here.");
    d->pos = name->pos;
    d->name = name->text;
    if (at(p, P_ASSIGN) || at(p, P_SEMI))
        fail(p, "global-variable", "There are no global variables.",
             "Declare it in a function, and pass it to those that need it.");
    expect(p, P_LPAREN, "A `(` was expected here.", NULL);
    d->params = parse_params(p);
    if (str_is(d->name, "main")) {
        bool plain = d->result->kind == K_VOID;
        bool result = str_is(d->result->name, "Result") && d->result->args[0] &&
                      d->result->args[0]->kind == K_VOID;
        if (d->params || !(plain || result))
            complain_at(name, "bad-main", "`main` has no parameters and returns no value.",
                        "Write `void main()` or `Result<void> main()`.");
    }
    if (at(p, P_ARROW) || at(p, P_COLON))
        fail(p, "habit-function", "The type that a function returns comes first.",
             "Write `int name(int x) { ... }`.");

    Contract **end = &d->contracts;
    while (at(p, K_REQUIRES) || at(p, K_ENSURES)) {
        Contract *c = alloc(sizeof(Contract));
        c->pos = p->t->pos;
        c->ensures = take(p)->kind == K_ENSURES;
        if (at(p, K_CASE)) {
            if (!c->ensures)
                fail(p, "bad-contract", "`case` can only follow `ensures`.", NULL);
            take(p);
            if (!at(p, T_TYPENAME))
                fail(p, "bad-pattern", "The name of a case was expected here.", NULL);
            c->only_case = parse_case_name(p)->text;
            c->names = parse_bindings(p);
            expect(p, P_ARROW, "A `->` was expected here.",
                   "Write `ensures case Some(i) -> i >= 0`.");
        }
        p->cx.no_struct = true;
        c->value = parse_expr(p);
        p->cx.no_struct = false;
        if (at(p, P_SEMI) || at(p, P_COMMA)) {
            complain(p, "bad-contract", "Nothing separates contracts from each other or the body.",
                     "Remove this.");
            take(p);
        }
        *end = c;
        end = &c->next;
    }
    d->body = parse_body(p);
}

static Decl *parse_declaration_or_skip(Parser *p) {
    jmp_buf here;
    Token *from = p->t;
    p->cx = (Context){0};
    if (setjmp(here)) {
        skip_from(p, from, false);
        return NULL;
    }
    p->recover = &here;
    Decl *d = alloc(sizeof(Decl));
    d->pos = p->t->pos;
    if (at(p, K_STRUCT) || at(p, K_ENUM)) {
        d->kind = take(p)->kind == K_STRUCT ? D_STRUCT : D_ENUM;
        Token *name = expect_type_name(p);
        d->pos = name->pos;
        d->name = name->text;
        if (d->kind == D_STRUCT) parse_struct(p, d);
        else parse_enum(p, d);
        if (at(p, P_SEMI)) {
            complain(p, "loose-semicolon", "No `;` follows a struct or an enum.", "Remove this `;`.");
            take(p);
        }
        return d;
    }
    fail_if_habit(p);
    if (at(p, K_MUT))
        fail(p, "global-variable", "There are no global variables.",
             "Declare it in a function, and pass it to those that need it.");
    if (!is_plain_type(p->t->kind) && !at(p, K_VOID) && !at(p, T_TYPENAME) && !at(p, T_NAME))
        fail(p, "expected-declaration", "Only a `struct`, an `enum` or a function can start here.",
             "Statements belong inside a function, such as `void main() { ... }`.");
    d->kind = D_FUNCTION;
    parse_function(p, d);
    return d;
}

Program *parse(Token *tokens, bool ampersand) {
    Parser p = {.start = tokens, .t = tokens, .amp = ampersand};
    Program *program = alloc(sizeof(Program));
    Decl **end = &program->decls;
    while (!at(&p, T_EOF)) {
        Decl *d = parse_declaration_or_skip(&p);
        if (!d) continue;
        *end = d;
        end = &d->next;
    }
    program->calls = p.calls;
    return program;
}
