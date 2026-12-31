// Writes a checked program as C. Every step of an expression goes into a variable of its own, so that
// C evaluates them in the order that the checker assumed.
//
// Values that own memory are listed in `owned` from the moment they exist until something takes them.
// Whatever is still listed at the end of a statement or a block is freed there.
#include "mote.h"

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    Str name;
    char *c; // its name in C
    int type;
    bool pointer, can_change;
} Var;

typedef struct {
    char *c; // NULL once it was taken
    int type;
} Owned;

typedef struct {
    Program *program;
    Var *vars;
    int var_count, var_cap;
    Owned *owned;
    int owned_count, owned_cap;
    int next;       // numbers the names in C
    int body;       // `owned` entries before this one belong to the parameters
    int loop;       // `owned` entries from here on belong to the body of the nearest loop
    int loop_label; // 0 if C's own `continue` does what is needed
    Decl *function;
} Gen;

static char *text(const char *format, ...) {
    va_list args, again;
    va_start(args, format);
    va_copy(again, args);
    int n = vsnprintf(NULL, 0, format, args);
    char *s = alloc((size_t)n + 1);
    vsnprintf(s, (size_t)n + 1, format, again);
    va_end(again);
    va_end(args);
    return s;
}

static char *gen_value(Gen *g, Expr *e);
static void gen_block(Gen *g, Stmt *s);

// ---- Types in C ----

static char *ctype(int id) {
    static const char *const names[] = {"void", "int32_t", "int64_t", "double", "uint8_t", "bool", "void", "mote_string"};
    if (id <= TY_STRING) return text("%s", names[id]);
    TypeKind kind = type_info(id).kind;
    return kind == TY_LIST ? text("mote_list") : kind == TY_MAP ? text("mote_map") : text("T%d", id);
}

static bool is_text_key(int map) { return type_info(map).a == TY_STRING; }

// One value inside an enum. `base` is the enum itself.
static char *payload(int type, int which, int n, const char *base) {
    return text("%s.u.c%d%s%d", base, which, is_boxed(type) ? "->f" : ".f", n);
}

static void define_payload(int id, int which) {
    int n = case_size(id, which);
    if (!n) return;
    printf("struct B%d_%d {", id, which);
    for (int i = 0; i < n; i++) printf(" %s f%d;", ctype(case_value(id, which, i)), i);
    printf(" };\n");
}

// C wants a type to be complete before it is used inside another.
static void define_type(int id, bool *done) {
    TypeInfo t = type_info(id);
    if (done[id] || t.kind < TY_OPTION) return;
    done[id] = true;
    int cases = case_count(id);
    if (t.kind == TY_STRUCT) {
        for (Param *f = t.decl->params; f; f = f->next) define_type(f->type->id, done);
        printf("struct T%d {", id);
        for (Param *f = t.decl->params; f; f = f->next)
            printf(" %s m_%.*s;", ctype(f->type->id), f->name.n, f->name.p);
        printf("%s };\n", t.decl->params ? "" : " char nothing;");
        return;
    }
    bool boxed = is_boxed(id), any = false;
    for (int i = 0; i < cases; i++) {
        if (boxed || !case_size(id, i)) continue;
        for (int k = 0; k < case_size(id, i); k++) define_type(case_value(id, i, k), done);
        define_payload(id, i);
    }
    printf("struct T%d { int32_t tag;", id);
    for (int i = 0; i < cases; i++) {
        if (!case_size(id, i)) continue;
        printf("%s B%d_%d %sc%d;", any ? "" : " union {", id, i, boxed ? "*" : "", i);
        any = true;
    }
    printf("%s };\n", any ? " } u;" : "");
}

static void copy_field(int type, const char *to, const char *from) {
    if (holds_memory(type)) printf(" copy%d(&%s, &%s);", type, to, from);
    else printf(" %s = %s;", to, from);
}

static void type_functions(int id) {
    TypeInfo t = type_info(id);
    char *c = ctype(id);
    int cases = case_count(id);
    bool boxed = is_boxed(id);
    for (int i = 0; i < cases; i++) { // a function that makes each case
        int n = case_size(id, i);
        printf("static inline T%d make%d_%d(", id, id, i);
        for (int k = 0; k < n; k++) printf("%s%s a%d", k ? ", " : "", ctype(case_value(id, i, k)), k);
        printf("%s) { T%d r; memset(&r, 0, sizeof r); r.tag = %d;", n ? "" : "void", id, i);
        if (boxed && n) printf(" r.u.c%d = mote_alloc(sizeof(B%d_%d));", i, id, i);
        for (int k = 0; k < n; k++) printf(" %s = a%d;", payload(id, i, k, "r"), k);
        printf(" return r; }\n");
    }
    if (t.kind == TY_OPTION || t.kind == TY_RESULT)
        for (int i = 0; i < 2; i++) { // a function that takes the value out of each case
            if (!case_size(id, i)) continue;
            printf("static inline %s take%d_%d(T%d *x) { %s v = %s;", ctype(case_value(id, i, 0)), id, i, id,
                   ctype(case_value(id, i, 0)), payload(id, i, 0, "(*x)"));
            if (boxed) printf(" mote_free(x->u.c%d, sizeof(B%d_%d));", i, id, i);
            printf(" memset(x, 0, sizeof *x); return v; }\n");
        }

    if (holds_memory(id)) {
        for (int i = 0; i < cases && boxed; i++) {
            int n = case_size(id, i);
            bool memory = false;
            if (!n) continue;
            printf("static void dropB%d_%d(void *p) { B%d_%d *x = p;", id, i, id, i);
            for (int k = 0; k < n; k++) {
                int v = case_value(id, i, k);
                if (holds_memory(v)) printf(" drop%d(&x->f%d);", v, k), memory = true;
            }
            printf(" (void)x; }\nstatic const mote_type DB%d_%d = {sizeof(B%d_%d), NULL, %s};\n", id, i, id, i,
                   memory ? text("dropB%d_%d", id, i) : "NULL");
        }
        printf("static void drop%d(void *p) { %s *x = p;", id, c);
        if (t.kind == TY_STRING) printf(" mote_string_drop(x);");
        if (t.kind == TY_LIST) printf(" mote_list_drop(x, &D%d);", t.a);
        if (t.kind == TY_MAP) printf(" mote_map_drop(x, %d, &D%d);", is_text_key(id), t.b);
        if (t.kind == TY_STRUCT)
            for (Param *f = t.decl->params; f; f = f->next)
                if (holds_memory(f->type->id))
                    printf(" drop%d(&x->m_%.*s);", f->type->id, f->name.n, f->name.p);
        for (int i = 0; i < cases; i++) {
            int n = case_size(id, i);
            if (!n) continue;
            printf(" if (x->tag == %d) {", i);
            if (boxed) printf(" mote_drop_block(x->u.c%d, 1, sizeof(B%d_%d), &DB%d_%d);", i, id, i, id, i);
            for (int k = 0; k < n && !boxed; k++)
                if (holds_memory(case_value(id, i, k)))
                    printf(" drop%d(&x->u.c%d.f%d);", case_value(id, i, k), i, k);
            printf(" }");
        }
        printf(" }\nstatic void copy%d(void *to, const void *from) { %s *r = to; const %s *x = from;", id, c, c);
        if (t.kind == TY_STRING) printf(" *r = mote_string_copy(x);");
        if (t.kind == TY_LIST) printf(" *r = mote_list_copy(x, &D%d);", t.a);
        if (t.kind == TY_MAP) printf(" *r = mote_map_copy(x, %d, &D%d);", is_text_key(id), t.b);
        if (t.kind == TY_STRUCT)
            for (Param *f = t.decl->params; f; f = f->next)
                copy_field(f->type->id, text("r->m_%.*s", f->name.n, f->name.p),
                           text("x->m_%.*s", f->name.n, f->name.p));
        if (cases) printf("%s memset(r, 0, sizeof *r); r->tag = x->tag;", boxed ? " mote_enter(0);" : "");
        for (int i = 0; i < cases; i++) {
            int n = case_size(id, i);
            if (!n) continue;
            printf(" if (x->tag == %d) {", i);
            if (boxed) printf(" r->u.c%d = mote_alloc(sizeof(B%d_%d));", i, id, i);
            for (int k = 0; k < n; k++)
                copy_field(case_value(id, i, k), payload(id, i, k, "(*r)"), payload(id, i, k, "(*x)"));
            printf(" }");
        }
        printf(" }\n");
        printf("static const mote_type D%d = {sizeof(%s), copy%d, drop%d};\n", id, c, id, id);
    } else {
        printf("static const mote_type D%d = {sizeof(%s), NULL, NULL};\n", id, c);
    }
}

static void gen_types(void) {
    int n = type_count();
    bool *done = alloc(sizeof(bool) * (size_t)n);
    for (int id = 1; id < n; id++) {
        if (type_info(id).kind < TY_OPTION) continue;
        Str name = type_name(id);
        printf("typedef struct T%d T%d; // %.*s\n", id, id, name.n, name.p);
        for (int i = 0; i < case_count(id); i++)
            if (case_size(id, i)) printf("typedef struct B%d_%d B%d_%d;\n", id, i, id, i);
    }
    for (int id = 1; id < n; id++) define_type(id, done);
    for (int id = 1; id < n; id++)
        if (is_boxed(id))
            for (int i = 0; i < case_count(id); i++) define_payload(id, i);
    for (int id = 1; id < n; id++) {
        if (id == TY_VOID) continue;
        printf("static const mote_type D%d;", id);
        if (holds_memory(id)) printf(" static void drop%d(void *p); static void copy%d(void *to, const void *from);", id, id);
        printf("\n");
    }
    for (int id = 1; id < n; id++)
        if (id != TY_VOID) type_functions(id);
}

// ---- Names and owned values ----

static Var *find_var(Gen *g, Str name) {
    int i = g->var_count - 1;
    while (!same(g->vars[i].name, name)) i--;
    return &g->vars[i];
}

static void add_var(Gen *g, Str name, char *c, int type, bool pointer, bool can_change) {
    if (g->var_count == g->var_cap) {
        Var *bigger = alloc(sizeof(Var) * (size_t)(g->var_cap * 2 + 32));
        if (g->vars) memcpy(bigger, g->vars, sizeof(Var) * (size_t)g->var_count);
        g->vars = bigger;
        g->var_cap = g->var_cap * 2 + 32;
    }
    g->vars[g->var_count++] = (Var){name, c, type, pointer, can_change};
}

static char *var_name(Gen *g, Str name) { return text("v_%.*s_%d", name.n, name.p, ++g->next); }

static void own(Gen *g, char *c, int type) {
    if (!holds_memory(type)) return;
    if (g->owned_count == g->owned_cap) {
        Owned *bigger = alloc(sizeof(Owned) * (size_t)(g->owned_cap * 2 + 32));
        if (g->owned) memcpy(bigger, g->owned, sizeof(Owned) * (size_t)g->owned_count);
        g->owned = bigger;
        g->owned_cap = g->owned_cap * 2 + 32;
    }
    g->owned[g->owned_count++] = (Owned){c, type};
}

// Something else owns this value from now on.
static void taken(Gen *g, char *c) {
    for (int i = g->owned_count - 1; i >= 0; i--)
        if (g->owned[i].c == c) {
            g->owned[i].c = NULL;
            return;
        }
}

static void drop_from(Gen *g, int first) {
    for (int i = g->owned_count - 1; i >= first; i--)
        if (g->owned[i].c) printf("drop%d(&%s);\n", g->owned[i].type, g->owned[i].c);
}

static void release(Gen *g, int first) {
    drop_from(g, first);
    g->owned_count = first;
}

static char *temp(Gen *g, int type, const char *value) {
    char *name = text("t%d", ++g->next);
    printf("%s %s = %s;\n", ctype(type), name, value);
    own(g, name, type);
    return name;
}

// ---- Expressions ----

static char *text_literal(Str source) {
    char *s = alloc((size_t)source.n * 4 + 40), *p = s;
    int n = 0;
    p += sprintf(p, "MOTE_LIT(\"");
    for (int i = 1; i < source.n - 1; i++, n++) {
        unsigned char ch = (unsigned char)source.p[i];
        if (ch == '\\') p += sprintf(p, "\\%c", source.p[++i]);
        else if (ch < 0x20 || ch >= 0x7F || ch == '?') p += sprintf(p, "\\%03o", ch);
        else *p++ = (char)ch;
    }
    sprintf(p, "\", %d)", n);
    return s;
}

static char *number_literal(Str digits, int type) {
    if (type == TY_DOUBLE) return text("(%.*s.0)", digits.n, digits.p);
    if (type == TY_LONG) {
        if (str_is(digits, "-9223372036854775808")) return text("INT64_MIN");
        return text("INT64_C(%.*s)", digits.n, digits.p);
    }
    if (str_is(digits, "-2147483648")) return text("INT32_MIN");
    return text("(%.*s)", digits.n, digits.p);
}

static bool is_stored(Expr *e) { return e->kind == E_NAME || e->kind == E_FIELD || e->kind == E_INDEX; }

// Something that has an address in C: a variable, a field or an item.
static char *gen_place(Gen *g, Expr *e) {
    if (e->kind == E_NAME) {
        Var *v = find_var(g, e->text);
        return v->pointer ? text("(*%s)", v->c) : v->c;
    }
    if (!is_stored(e)) return gen_value(g, e);
    char *base = gen_place(g, e->left);
    if (e->kind == E_FIELD) {
        if (type_info(e->left->type).kind != TY_STRUCT) return text("%s.len", base);
        return text("%s.m_%.*s", base, e->text.n, e->text.p);
    }
    char *index = gen_value(g, e->right);
    index = temp(g, TY_INT, text("mote_index(%s, %s.len, %d)", index, base, e->pos.line));
    return text("((%s *)%s.p)[%s]", ctype(e->type), base, index);
}

// The address of a value that is only looked at.
static char *gen_ref(Gen *g, Expr *e) {
    if (is_stored(e) && !e->to) return text("&%s", gen_place(g, e));
    char *value = gen_value(g, e);
    if (is_copied(e->type)) value = temp(g, e->to ? e->to : e->type, value);
    return text("&%s", value);
}

static char *operator_name(Kind op) {
    switch (op) {
    case P_PLUS: case P_PLUSEQ: return "add";
    case P_MINUS: case P_MINUSEQ: return "sub";
    case P_STAR: case P_STAREQ: return "mul";
    case P_SLASH: case P_SLASHEQ: return "div";
    default: return "rem";
    }
}

static char *number_name(int type) {
    return type == TY_INT ? "int" : type == TY_LONG ? "long" : type == TY_BYTE ? "byte" : "double";
}

static char *gen_binary(Gen *g, Expr *e) {
    static const char *const symbols[] = {"==", "!=", "<=", ">="};
    if (e->op == P_ANDAND || e->op == P_OROR) {
        char *t = temp(g, TY_BOOLEAN, gen_value(g, e->left));
        printf("if (%s%s) {\n", e->op == P_OROR ? "!" : "", t);
        int owned = g->owned_count;
        printf("%s = %s;\n", t, gen_value(g, e->right));
        release(g, owned);
        printf("}\n");
        return t;
    }
    const char *symbol = e->op == P_LT ? "<" : e->op == P_GT ? ">" : symbols[e->op >= P_EQ && e->op <= P_GE ? e->op - P_EQ : 0];
    int type = e->left->type;
    if (type == TY_STRING) {
        if (e->op == P_PLUS && !is_stored(e->left) && e->left->kind != E_LITERAL) {
            char *left = gen_value(g, e->left); // nobody else has this text, so add to it
            char *right = gen_ref(g, e->right);
            printf("mote_append(&%s, %s);\n", left, right);
            return left;
        }
        char *left = gen_ref(g, e->left), *right = gen_ref(g, e->right);
        if (e->op == P_PLUS) return temp(g, TY_STRING, text("mote_concat(%s, %s)", left, right));
        if (e->op == P_EQ || e->op == P_NE)
            return temp(g, TY_BOOLEAN, text("%smote_equal(%s, %s)", e->op == P_NE ? "!" : "", left, right));
        return temp(g, TY_BOOLEAN, text("mote_compare(%s, %s) %s 0", left, right, symbol));
    }
    if (type_info(type).kind == TY_ENUM) {
        char *left = gen_ref(g, e->left), *right = gen_ref(g, e->right);
        return temp(g, TY_BOOLEAN, text("(%s)->tag %s (%s)->tag", left, symbol, right));
    }
    char *left = gen_value(g, e->left), *right = gen_value(g, e->right);
    if (e->type == TY_BOOLEAN) return temp(g, TY_BOOLEAN, text("%s %s %s", left, symbol, right));
    return temp(g, e->type, text("mote_%s_%s(%s, %s, %d)", operator_name(e->op), number_name(e->type), left,
                                 right, e->pos.line));
}

// The key of a map, given away or only looked at.
static char *gen_key(Gen *g, Expr *e, int map, bool take) {
    if (!is_text_key(map)) return text("(mote_key){.n = %s}", gen_value(g, e));
    if (!take) return text("(mote_key){.s = *(%s)}", gen_ref(g, e));
    return gen_value(g, e); // wrapped by the caller, which also takes it
}

static char *gen_copy(Gen *g, int type, const char *place) {
    if (!holds_memory(type)) return temp(g, type, place);
    char *name = text("t%d", ++g->next);
    printf("%s %s; copy%d(&%s, &%s);\n", ctype(type), name, type, name, place);
    own(g, name, type);
    return name;
}

static char *gen_builtin(Gen *g, Expr *e) {
    Item *a = e->items, *b = a ? a->next : NULL, *d = b ? b->next : NULL;
    Str f = e->text;
    int line = e->pos.line, type = e->type;
    int first = a ? a->value->type : 0;
#define IS(name) str_is(f, name)
    if (IS("print")) {
        if (first == TY_STRING) printf("mote_print(%s);\n", gen_ref(g, a->value));
        else printf("mote_print_%s(%s);\n", first == TY_BOOLEAN ? "bool" : first == TY_DOUBLE ? "double" : "long", gen_value(g, a->value));
        return "";
    }
    if (IS("toString"))
        return temp(g, type, text("mote_from_%s(%s)", first == TY_BOOLEAN ? "bool" : first == TY_DOUBLE ? "double" : "long", gen_value(g, a->value)));
    if (IS("toInt") || IS("toLong") || IS("toDouble") || IS("toByte")) {
        char *x = gen_value(g, a->value);
        if (IS("toDouble")) return temp(g, type, text("(double)%s", x));
        const char *range = IS("toInt") ? "INT32_MIN, INT32_MAX" : IS("toLong") ? "INT64_MIN, INT64_MAX" : "0, 255";
        return temp(g, type, text("(%s)mote_%s(%s, %s, %d)", ctype(type), first == TY_DOUBLE ? "whole" : "fit", x, range, line));
    }
    if (IS("copy")) {
        if (!is_stored(a->value)) return gen_value(g, a->value);
        return gen_copy(g, type, gen_place(g, a->value));
    }
    if (IS("stop")) {
        printf("mote_stop_text(%d, %s);\n", line, gen_ref(g, a->value));
        return "";
    }

    if (IS("add") || IS("insert") || IS("removeLast") || IS("removeAt") || IS("swap")) {
        char *list = gen_ref(g, a->value), *item = ctype(type_info(first).a);
        if (IS("removeLast"))
            return temp(g, type, text("(%s)->len ? make%d_1(((%s *)(%s)->p)[--(%s)->len]) : make%d_0()", list, type,
                                      item, list, list, type));
        char *x = gen_value(g, b->value);
        if (IS("add")) {
            printf("*(%s *)mote_list_add(%s, sizeof(%s)) = %s;\n", item, list, item, x);
            taken(g, x);
            return "";
        }
        if (IS("removeAt")) {
            char *name = text("t%d", ++g->next);
            printf("%s %s; mote_list_remove(%s, %s, sizeof(%s), &%s, %d);\n", item, name, list, x, item, name, line);
            own(g, name, type);
            return name;
        }
        char *y = gen_value(g, d->value);
        if (IS("swap")) {
            printf("mote_list_swap(%s, %s, %s, sizeof(%s), %d);\n", list, x, y, item, line);
        } else {
            printf("*(%s *)mote_list_insert(%s, %s, sizeof(%s), %d) = %s;\n", item, list, x, item, line, y);
            taken(g, y);
        }
        return "";
    }
    if (IS("put") || IS("get") || IS("has") || IS("remove") || IS("keys")) {
        char *map = gen_ref(g, a->value), *item = ctype(type_info(first).b);
        int key_text = is_text_key(first), value = type_info(first).b;
        if (IS("keys")) {
            char *list = temp(g, type, text("mote_list_sized((%s)->len, sizeof(%s))", map, ctype(type_info(first).a)));
            printf("for (int32_t i = 0, n = 0; i < (%s)->used; i++) if ((%s)->entries[i].live) ((%s *)%s.p)[n++] = ", map,
                   map, ctype(type_info(first).a), list);
            if (key_text) printf("mote_string_copy(&(%s)->entries[i].key.s);\n", map);
            else printf("(%s)(%s)->entries[i].key.n;\n", ctype(type_info(first).a), map);
            return list;
        }
        char *key = gen_key(g, b->value, first, IS("put"));
        if (IS("put")) {
            char *y = gen_value(g, d->value), *x = text("t%d", ++g->next);
            printf("%s %s = %s;\n", item, x, y); // a literal has no address
            printf("mote_map_put(%s, %s, %d, &%s, &D%d);\n", map,
                   key_text ? text("(mote_key){.s = %s}", key) : key, key_text, x, value);
            taken(g, y);
            taken(g, key);
            return "";
        }
        if (IS("remove")) {
            char *out = text("t%d", ++g->next);
            printf("%s %s;\n", item, out);
            return temp(g, type, text("mote_map_remove(%s, %s, %d, &%s, sizeof(%s)) ? make%d_1(%s) : make%d_0()", map, key,
                                      key_text, out, item, type, out, type));
        }
        char *found = text("t%d", ++g->next);
        printf("%s *%s = mote_map_find(%s, %s, %d, sizeof(%s));\n", item, found, map, key, key_text, item);
        if (IS("has")) return temp(g, type, text("%s != NULL", found));
        char *result = temp(g, type, text("make%d_0()", type));
        printf("if (%s) {\n%s c;", found, item);
        if (holds_memory(value)) printf(" copy%d(&c, %s);", value, found);
        else printf(" c = *%s;", found);
        printf(" %s = make%d_1(c);\n}\n", result, type);
        return result;
    }
    if (IS("orElse")) {
        char *option = gen_value(g, a->value);
        char *other = gen_value(g, b->value), *result = text("t%d", ++g->next);
        printf("%s %s;\nif (%s.tag == 1) { %s = take%d_1(&%s);", ctype(type), result, option, result, first, option);
        if (holds_memory(type)) {
            char *unused = text("t%d", ++g->next);
            printf(" %s %s = %s; drop%d(&%s);", ctype(type), unused, other, type, unused);
        }
        printf(" } else { %s = %s; }\n", result, other);
        taken(g, other);
        own(g, result, type);
        return result;
    }
    if (IS("orStop") || IS("orFail")) {
        char *option = gen_value(g, a->value), *message = gen_ref(g, b->value);
        if (IS("orFail"))
            return temp(g, type, text("%s.tag == 1 ? make%d_0(take%d_1(&%s)) : make%d_1(mote_string_copy(%s))", option, type,
                                      first, option, type, message));
        printf("if (%s.tag == 0) mote_stop_text(%d, %s);\n", option, line, message);
        return temp(g, type, text("take%d_1(&%s)", first, option));
    }

    if (IS("slice")) {
        char *s = gen_ref(g, a->value), *start = gen_value(g, b->value), *end = gen_value(g, d->value);
        return temp(g, type, text("mote_slice(%s, %s, %s, %d)", s, start, end, line));
    }
    char *x = a ? gen_ref(g, a->value) : NULL, *y = b ? gen_ref(g, b->value) : NULL;
    if (IS("countBytes")) return temp(g, type, text("(%s)->len", x));
    if (IS("countChars")) return temp(g, type, text("mote_count_chars(%s)", x));
    if (IS("split")) return temp(g, type, text("mote_split(%s, %s, %d)", x, y, line));
    if (IS("join")) return temp(g, type, text("mote_join(%s, %s)", x, y));
    if (IS("chars")) return temp(g, type, text("mote_chars(%s)", x));
    if (IS("trim")) return temp(g, type, text("mote_trim(%s)", x));
    if (IS("toBytes")) return temp(g, type, text("mote_to_bytes(%s)", x));
    if (IS("find")) {
        char *at = temp(g, TY_INT, text("mote_find(%s, %s)", x, y));
        return temp(g, type, text("%s >= 0 ? make%d_1(%s) : make%d_0()", at, type, at, type));
    }
    // The rest may fail: they return whether they worked, and store either a value or a message.
    int out = type_info(type).a;
    char *value = text("t%d", ++g->next), *error = text("t%d", ++g->next), *call;
    printf("%s %s;\nmote_string %s;\n", out == TY_INT ? "int64_t" : ctype(out), value, error);
    if (IS("readInput")) call = text("mote_read_input(&%s, &%s)", value, error);
    else if (IS("readBytes")) call = text("mote_read_bytes(&%s, &%s)", value, error);
    else if (IS("fromBytes")) call = text("mote_from_bytes(%s, &%s, &%s)", x, value, error);
    else if (IS("parseDouble")) call = text("mote_parse_double(%s, &%s, &%s)", x, value, error);
    else call = text("mote_parse_whole(%s, %s, &%s, &%s)", x, IS("parseInt") ? "INT32_MIN, INT32_MAX" : "INT64_MIN, INT64_MAX", value, error);
    return temp(g, type, text("%s ? make%d_0(%s%s) : make%d_1(%s)", call, type, out == TY_INT ? "(int32_t)" : "", value, type, error));
#undef IS
}

static char *join_text(char *list, const char *more) { return *list ? text("%s, %s", list, more) : text("%s", more); }

static char *gen_call(Gen *g, Expr *e) {
    Decl *f = find_decl(g->program, D_FUNCTION, e->text);
    if (!f) return gen_builtin(g, e);
    char *args = "";
    int n = 0;
    for (Param *p = f->params; p; p = p->next) n++;
    char **values = alloc(sizeof(char *) * (size_t)(n + 1));
    n = 0;
    Item *a = e->items;
    for (Param *p = f->params; p; p = p->next, a = a->next) {
        bool lent = p->mark == BORROW_REF || p->mark == BORROW_MUT_REF;
        values[n] = lent ? gen_ref(g, a->value) : gen_value(g, a->value);
        args = join_text(args, values[n++]);
    }
    for (int i = 0; i < n; i++) taken(g, values[i]);
    char *call = text("f_%.*s(%s)", f->name.n, f->name.p, args);
    if (e->type != TY_VOID && f->result->id != TY_VOID) return temp(g, e->type, call);
    printf("%s;\n", call);
    return "";
}

static void leave_function(Gen *g) {
    drop_from(g, g->body);
    printf("goto leave;\n");
}

// Works out a value, and returns something that C can read later without any effect: a constant, or
// a variable that will not change. If it owns memory, whoever uses it must call `taken`.
static char *gen_plain(Gen *g, Expr *e) {
    Str digits;
    if (whole_literal(e, &digits)) return number_literal(digits, e->type);
    switch (e->kind) {
    case E_LITERAL:
        if (e->op == T_TEXT) return text_literal(e->text);
        if (e->op == T_DOUBLE) {
            char *s = alloc((size_t)e->text.n + 1);
            for (int i = 0, n = 0; i < e->text.n; i++)
                if (e->text.p[i] != '_') s[n++] = e->text.p[i];
            return s;
        }
        return text("%.*s", e->text.n, e->text.p);
    case E_NAME: case E_FIELD: case E_INDEX: {
        char *place = gen_place(g, e);
        if (is_copied(e->type)) return temp(g, e->type, place);
        char *value = temp(g, e->type, place);
        if (holds_memory(e->type)) printf("memset(&%s, 0, sizeof %s);\n", place, place);
        return value;
    }
    case E_CALL: return gen_call(g, e);
    case E_STRUCT: {
        if (type_info(e->type).kind == TY_MAP) return temp(g, e->type, "{0}");
        char *fields = "";
        int n = 0;
        for (Item *i = e->items; i; i = i->next) n++;
        char **values = alloc(sizeof(char *) * (size_t)(n + 1));
        n = 0;
        for (Item *i = e->items; i; i = i->next) {
            values[n] = gen_value(g, i->value);
            fields = join_text(fields, text(".m_%.*s = %s", i->name.n, i->name.p, values[n++]));
        }
        for (int i = 0; i < n; i++) taken(g, values[i]);
        return temp(g, e->type, text("{%s}", *fields ? fields : "0"));
    }
    case E_CASE: {
        char *args = "";
        int n = 0, which = find_case(e->type, e->text);
        char **values = alloc(sizeof(char *) * (size_t)(case_size(e->type, which) + 1));
        for (Item *i = e->items; i; i = i->next) {
            values[n] = gen_value(g, i->value);
            args = join_text(args, values[n++]);
        }
        for (int i = 0; i < n; i++) taken(g, values[i]);
        return temp(g, e->type, text("make%d_%d(%s)", e->type, which, args));
    }
    case E_LIST: {
        int n = 0, item = type_info(e->type).a;
        for (Item *i = e->items; i; i = i->next) n++;
        char **values = alloc(sizeof(char *) * (size_t)(n + 1));
        n = 0;
        for (Item *i = e->items; i; i = i->next) values[n++] = gen_value(g, i->value);
        for (int i = 0; i < n; i++) taken(g, values[i]);
        char *list = temp(g, e->type, n ? text("mote_list_sized(%d, sizeof(%s))", n, ctype(item)) : "{0}");
        for (int i = 0; i < n; i++) printf("((%s *)%s.p)[%d] = %s;\n", ctype(item), list, i, values[i]);
        return list;
    }
    case E_TRY: {
        char *result = gen_value(g, e->left);
        int from = e->left->type, to = g->function->result->id;
        printf("if (%s.tag == 1) {\nresult = make%d_1(take%d_1(&%s));\n", result, to, from, result);
        leave_function(g);
        printf("}\n");
        return e->type == TY_VOID || !case_size(from, 0) ? "" : temp(g, e->type, text("take%d_0(&%s)", from, result));
    }
    case E_UNARY: {
        char *x = gen_value(g, e->left);
        if (e->op == P_NOT) return temp(g, TY_BOOLEAN, text("!%s", x));
        if (e->type == TY_DOUBLE) return temp(g, e->type, text("-%s", x));
        return temp(g, e->type, text("mote_sub_%s(0, %s, %d)", number_name(e->type), x, e->pos.line));
    }
    case E_BINARY: return gen_binary(g, e);
    }
    return "";
}

static char *gen_value(Gen *g, Expr *e) {
    char *value = gen_plain(g, e);
    return e->to ? text("((%s)%s)", ctype(e->to), value) : value;
}

// ---- Statements ----

// The braces around each step end the life of its variables in C, which keeps the stack small.
static char *gen_condition(Gen *g, Expr *e) {
    int owned = g->owned_count;
    char *name = text("t%d", ++g->next);
    printf("bool %s;\n{\n", name);
    char *value = gen_value(g, e);
    printf("%s = %s;\n", name, value);
    release(g, owned);
    printf("}\n");
    return name;
}

// Gives names to the values that a case carries. `base` is the enum itself.
static void gen_bindings(Gen *g, Name *names, int type, int which, const char *base, bool lent, bool can_change) {
    int n = 0;
    for (Name *b = names; b; b = b->next, n++) {
        char *from = payload(type, which, n, base), *name = var_name(g, b->text);
        int value = case_value(type, which, n);
        printf("%s %s%s = %s%s;\n", ctype(value), lent ? "*" : "", name, lent ? "&" : "", from);
        if (!lent && holds_memory(value)) {
            printf("memset(&%s, 0, sizeof %s);\n", from, from);
            own(g, name, value);
        }
        add_var(g, b->text, name, value, lent, can_change);
    }
}

static void gen_switch(Gen *g, Stmt *s) {
    Expr *e = s->value;
    int type = e->type;
    bool lent = s->mark != BORROW_NONE, on_map = false;
    char *value;
    if (lent && e->kind == E_INDEX && type_info(e->left->type).kind == TY_MAP) {
        int map = e->left->type;
        char *place = gen_place(g, e->left), *key = gen_key(g, e->right, map, false), *item = ctype(type_info(map).b);
        on_map = true;
        value = text("t%d", ++g->next);
        printf("%s *%s = mote_map_find(&%s, %s, %d, sizeof(%s));\n", item, value, place, key, is_text_key(map), item);
    } else if (lent) {
        value = text("t%d", ++g->next);
        printf("%s *%s = %s;\n", ctype(type), value, gen_ref(g, e));
        value = text("(*%s)", value);
    } else {
        value = gen_value(g, e);
        if (type == TY_STRING && e->kind == E_LITERAL) value = temp(g, type, value);
    }
    int vars = g->var_count, owned = g->owned_count;
    for (Arm *a = s->arms; a; a = a->next) {
        int which = a->kind == ARM_CASE ? find_case(type, a->text) : -1;
        if (a != s->arms) printf("else ");
        if (a->kind == ARM_DEFAULT) {
            printf("{\n");
        } else if (on_map) {
            printf("if (%s%s) {\n", which ? "" : "!", value);
            if (which && a->names) {
                char *name = var_name(g, a->names->text);
                printf("%s *%s = %s;\n", ctype(case_value(type, 1, 0)), name, value);
                add_var(g, a->names->text, name, case_value(type, 1, 0), true, s->mark == BORROW_MUT_REF);
            }
        } else if (which >= 0) {
            printf("if (%s.tag == %d) {\n", value, which);
            gen_bindings(g, a->names, type, which, value, lent, s->mark == BORROW_MUT_REF);
        } else if (type == TY_STRING) {
            printf("if (mote_equal(&%s, &%s)) {\n", value, text_literal(a->text));
        } else if (type == TY_BOOLEAN) {
            printf("if (%s == %.*s) {\n", value, a->text.n, a->text.p);
        } else {
            Str digits;
            Expr number = {.kind = E_LITERAL, .op = T_INT, .text = a->text};
            whole_literal(&number, &digits);
            if (a->negative) {
                char *signed_text = text("-%.*s", digits.n, digits.p);
                digits = (Str){signed_text, digits.n + 1};
            }
            printf("if (%s == %s) {\n", value, number_literal(digits, type));
        }
        gen_block(g, a->body);
        release(g, owned);
        g->var_count = vars;
        printf("}\n");
    }
}

// The body of a loop. `label` is where `continue` goes, or 0 for C's own.
static void gen_loop_body(Gen *g, Stmt *body, int label) {
    int loop = g->loop, outer = g->loop_label;
    g->loop = g->owned_count;
    g->loop_label = label;
    gen_block(g, body);
    g->loop = loop;
    g->loop_label = outer;
}

static void gen_count(Gen *g, Stmt *s) {
    int type = s->type->id, vars = g->var_count, owned = g->owned_count, label = ++g->next;
    char *name = var_name(g, s->name), *start = gen_value(g, s->value);
    printf("%s %s = %s;\n", ctype(type), name, start);
    release(g, owned);
    add_var(g, s->name, name, type, false, false);
    printf("for (;;) {\n");
    printf("if (!%s) break;\n{\n", gen_condition(g, s->condition));
    gen_loop_body(g, s->body, label);
    printf("}\nagain%d:;\n{\n", label);
    char *step = s->step ? gen_value(g, s->step) : "1";
    printf("%s = mote_%s_%s(%s, %s, %d);\n", name, operator_name(s->op), number_name(type), name, step, s->pos.line);
    release(g, owned);
    printf("}\n}\n");
    g->var_count = vars;
}

static void gen_each(Gen *g, Stmt *s) {
    int item = s->type->id, vars = g->var_count, owned = g->owned_count;
    bool pointer = s->mark != BORROW_NONE;
    char *list = text("t%d", ++g->next), *i = text("t%d", ++g->next), *name = var_name(g, s->name), *c = ctype(item);
    if (pointer || is_copied(item)) {
        printf("mote_list *%s = %s;\n", list, gen_ref(g, s->value));
    } else {
        char *value = gen_value(g, s->value); // a variable of its own, which nothing else changes
        printf("mote_list *%s = &%s;\n", list, value);
    }
    printf("for (int32_t %s = 0; %s < %s->len; %s++) {\n", i, i, list, i);
    int loop = g->loop, outer = g->loop_label;
    g->loop = g->owned_count;
    g->loop_label = 0;
    printf("%s %s%s = %s((%s *)%s->p)[%s];\n", c, pointer ? "*" : "", name, pointer ? "&" : "", c, list, i);
    int body = g->owned_count;
    if (!pointer && holds_memory(item)) {
        printf("memset(&((%s *)%s->p)[%s], 0, sizeof(%s));\n", c, list, i, c);
        own(g, name, item);
    }
    add_var(g, s->name, name, item, pointer, s->mark == BORROW_MUT_REF);
    gen_block(g, s->body);
    release(g, body);
    printf("}\n");
    g->loop = loop;
    g->loop_label = outer;
    g->var_count = vars;
    release(g, owned);
}

static void gen_statement(Gen *g, Stmt *s) {
    int owned = g->owned_count;
    switch (s->kind) {
    case S_DECLARE: {
        char *name = var_name(g, s->name);
        printf("%s %s;\n{\n", ctype(s->type->id), name);
        char *value = gen_value(g, s->value);
        printf("%s = %s;\n", name, value);
        taken(g, value);
        release(g, owned);
        printf("}\n");
        own(g, name, s->type->id);
        add_var(g, s->name, name, s->type->id, false, s->mark == MUT_ONLY);
        return;
    }
    case S_ASSIGN: {
        printf("{\n");
        char *place = gen_place(g, s->target);
        int type = s->target->type;
        if (s->op != P_ASSIGN && type == TY_STRING) {
            printf("mote_append(&%s, %s);\n", place, gen_ref(g, s->value));
        } else if (s->op != P_ASSIGN) {
            char *value = gen_value(g, s->value);
            printf("%s = mote_%s_%s(%s, %s, %d);\n", place, operator_name(s->op), number_name(type), place, value, s->pos.line);
        } else {
            char *value = gen_value(g, s->value);
            if (holds_memory(type)) printf("drop%d(&%s);\n", type, place);
            printf("%s = %s;\n", place, value);
            taken(g, value);
        }
        break;
    }
    case S_EXPR:
        printf("{\n");
        gen_value(g, s->value);
        break;
    case S_IF: {
        int label = ++g->next; // jumping to the end keeps a long chain of `else if` flat in C
        do {
            printf("if (%s) {\n", gen_condition(g, s->value));
            gen_block(g, s->body);
            printf("goto end%d;\n}\n", label);
            s = s->other;
        } while (s && s->chained);
        printf("{\n");
        gen_block(g, s);
        printf("}\nend%d:;\n", label);
        return;
    }
    case S_WHILE:
        printf("for (;;) {\n");
        printf("if (!%s) break;\n", gen_condition(g, s->value));
        gen_loop_body(g, s->body, 0);
        printf("}\n");
        return;
    case S_COUNT:
        printf("{\n");
        gen_count(g, s);
        printf("}\n");
        return;
    case S_EACH:
        printf("{\n");
        gen_each(g, s);
        printf("}\n");
        return;
    case S_SWITCH:
        printf("{\n");
        gen_switch(g, s);
        break;
    case S_RETURN:
        printf("{\n");
        if (s->value) {
            char *value = gen_value(g, s->value);
            printf("result = %s;\n", value);
            taken(g, value);
        }
        leave_function(g);
        printf("}\n");
        g->owned_count = owned;
        return;
    case S_BREAK: case S_CONTINUE:
        drop_from(g, g->loop);
        if (s->kind == S_BREAK) printf("break;\n");
        else if (g->loop_label) printf("goto again%d;\n", g->loop_label);
        else printf("continue;\n");
        return;
    }
    release(g, owned);
    printf("}\n");
}

static void gen_block(Gen *g, Stmt *s) {
    int vars = g->var_count, owned = g->owned_count;
    for (; s; s = s->next) gen_statement(g, s);
    release(g, owned);
    g->var_count = vars;
}

// ---- Functions ----

static void gen_contract(Gen *g, Contract *k) {
    int vars = g->var_count, result = g->function->result->id;
    printf("{\n");
    if (k->ensures && result != TY_VOID) add_var(g, (Str){"result", 6}, "result", result, false, false);
    if (k->only_case.n) {
        int which = find_case(result, k->only_case);
        printf("if (result.tag == %d) {\n", which);
        gen_bindings(g, k->names, result, which, "result", true, false);
    }
    printf("if (!%s) mote_stop(%d, \"broken-%s\", \"%s\");\n", gen_condition(g, k->value), k->pos.line, k->ensures ? "ensures" : "requires",
           k->ensures ? "The function did not keep its promise." : "The caller did not meet a requirement.");
    if (k->only_case.n) printf("}\n");
    printf("}\n");
    g->var_count = vars;
}

static void gen_signature(Decl *f) {
    printf("static %s f_%.*s(", ctype(f->result->id), f->name.n, f->name.p);
    int n = 0;
    for (Param *p = f->params; p; p = p->next)
        printf("%s%s %sp%d", n ? ", " : "", ctype(p->type->id), p->mark == BORROW_REF || p->mark == BORROW_MUT_REF ? "*" : "", n), n++;
    printf("%s)", n ? "" : "void");
}

static void gen_function(Gen *g, Decl *f) {
    g->function = f;
    g->var_count = g->owned_count = 0;
    gen_signature(f);
    printf(" {\nmote_enter(%d);\n", f->pos.line);
    if (f->result->id != TY_VOID) printf("%s result = {0};\n", ctype(f->result->id));
    int n = 0;
    for (Param *p = f->params; p; p = p->next, n++) {
        bool lent = p->mark == BORROW_REF || p->mark == BORROW_MUT_REF;
        char *name = text("p%d", n);
        add_var(g, p->name, name, p->type->id, lent, p->mark == MUT_ONLY || p->mark == BORROW_MUT_REF);
        if (!lent) own(g, name, p->type->id);
    }
    g->body = g->owned_count;
    for (Contract *k = f->contracts; k; k = k->next)
        if (!k->ensures) gen_contract(g, k);
    printf("{\n");
    gen_block(g, f->body);
    printf("}\nleave:;\n");
    for (Contract *k = f->contracts; k; k = k->next)
        if (k->ensures) gen_contract(g, k);
    release(g, 0);
    printf("%s}\n", f->result->id != TY_VOID ? "return result;\n" : "");
}

void generate(Program *program) {
    Gen g = {.program = program};
    printf("// Written by the Mote compiler.\n#include \"mote_runtime.h\"\n");
    gen_types();
    for (Decl *d = program->decls; d; d = d->next)
        if (d->kind == D_FUNCTION) gen_signature(d), printf(";\n");
    for (Decl *d = program->decls; d; d = d->next)
        if (d->kind == D_FUNCTION) gen_function(&g, d);
    int result = find_decl(program, D_FUNCTION, (Str){"main", 4})->result->id;
    printf("static int start(void) {\n");
    if (result == TY_VOID) printf("f_main();\n");
    else printf("T%d r = f_main();\nif (r.tag == 1) return mote_failed(&r.u.c1.f0);\n", result);
    printf("return 0;\n}\nint main(void) { return mote_run(start); }\n");
}
