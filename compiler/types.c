// The table of types, and small helpers that several passes use.
#include "mote.h"

#include <stdlib.h>
#include <string.h>

typedef struct {
    TypeInfo info;
    signed char boxed, memory; // answers already worked out: 0 unknown, 1 no, 2 yes
} Row;

static Row *rows;
static int row_count, row_cap;

static int add_row(TypeKind kind, Decl *decl, int a, int b) {
    if (row_count == row_cap) {
        Row *bigger = alloc(sizeof(Row) * (size_t)(row_cap * 2 + 32));
        if (rows) memcpy(bigger, rows, sizeof(Row) * (size_t)row_count);
        rows = bigger;
        row_cap = row_cap * 2 + 32;
    }
    rows[row_count] = (Row){.info = {kind, decl, a, b}};
    return row_count++;
}

int make_type(TypeKind kind, Decl *decl, int a, int b) {
    if (!row_count)
        for (int k = TY_NONE; k <= TY_STRING; k++) add_row((TypeKind)k, NULL, 0, 0);
    for (int i = 0; i < row_count; i++) {
        TypeInfo t = rows[i].info;
        if (t.kind == kind && t.decl == decl && t.a == a && t.b == b) return i;
    }
    return add_row(kind, decl, a, b);
}

TypeInfo type_info(int id) { return rows[id].info; }
int type_count(void) { return row_count; }

bool is_copied(int id) { return id >= TY_INT && id <= TY_BOOLEAN; }
bool is_number(int id) { return id >= TY_INT && id <= TY_BYTE; }

static Str text_of(const char *s) { return (Str){s, (int)strlen(s)}; }

Str type_name(int id) {
    static const char *const names[] = {"unknown", "int",  "long",   "double", "byte",   "boolean",
                                        "void",    "String", "List<", "Map<",   "Option<", "Result<"};
    TypeInfo t = type_info(id);
    if (t.decl) return t.decl->name;
    if (t.kind <= TY_STRING) return text_of(names[t.kind]);
    Str a = type_name(t.a), b = t.b ? type_name(t.b) : (Str){0};
    if (a.n > 200 || b.n > 200) return text_of("a type with a very long name");
    char *s = alloc((size_t)(a.n + b.n) + 16);
    strcpy(s, names[t.kind]);
    strncat(s, a.p, (size_t)a.n);
    if (t.b) {
        strcat(s, ", ");
        strncat(s, b.p, (size_t)b.n);
    }
    strcat(s, ">");
    return text_of(s);
}

// ---- Cases ----

static EnumCase *enum_case(int id, int which) {
    EnumCase *c = type_info(id).decl->cases;
    while (which--) c = c->next;
    return c;
}

int case_count(int id) {
    TypeInfo t = type_info(id);
    if (t.kind == TY_OPTION || t.kind == TY_RESULT) return 2;
    int n = 0;
    if (t.kind == TY_ENUM)
        for (EnumCase *c = t.decl->cases; c; c = c->next) n++;
    return n;
}

Str case_name(int id, int which) {
    TypeInfo t = type_info(id);
    if (t.kind == TY_OPTION) return text_of(which ? "Some" : "None");
    if (t.kind == TY_RESULT) return text_of(which ? "Fail" : "Ok");
    return enum_case(id, which)->name;
}

int case_size(int id, int which) {
    TypeInfo t = type_info(id);
    if (t.kind == TY_OPTION) return which;
    if (t.kind == TY_RESULT) return which || t.a != TY_VOID;
    int n = 0;
    for (Param *v = enum_case(id, which)->values; v; v = v->next) n++;
    return n;
}

int case_value(int id, int which, int n) {
    TypeInfo t = type_info(id);
    if (t.kind == TY_OPTION) return t.a;
    if (t.kind == TY_RESULT) return which ? TY_STRING : t.a;
    Param *v = enum_case(id, which)->values;
    while (n--) v = v->next;
    return v->type->id;
}

int find_case(int id, Str name) {
    int n = case_count(id);
    for (int i = 0; i < n; i++)
        if (same(case_name(id, i), name)) return i;
    return -1;
}

// ---- What is inside a value ----

// Adds the types whose values are stored directly inside a value of this type.
static int add_inside(int id, int *list, int n, bool *seen) {
    TypeInfo t = type_info(id);
#define ADD(x)                                                                                     \
    do {                                                                                           \
        int inner = (x);                                                                           \
        if (!seen[inner]) seen[inner] = true, list[n++] = inner;                                   \
    } while (0)
    if (t.kind == TY_OPTION || t.kind == TY_RESULT) ADD(t.a);
    if (t.kind == TY_STRUCT)
        for (Param *f = t.decl->params; f; f = f->next) ADD(f->type->id);
    if (t.kind == TY_ENUM)
        for (EnumCase *c = t.decl->cases; c; c = c->next)
            for (Param *v = c->values; v; v = v->next) ADD(v->type->id);
#undef ADD
    return n;
}

bool is_boxed(int id) {
    TypeKind kind = type_info(id).kind;
    if (kind != TY_OPTION && kind != TY_RESULT && kind != TY_ENUM) return false;
    if (!rows[id].boxed) {
        bool *seen = alloc(sizeof(bool) * (size_t)row_count);
        int *list = alloc(sizeof(int) * (size_t)row_count);
        int n = add_inside(id, list, 0, seen);
        for (int i = 0; i < n; i++) n = add_inside(list[i], list, n, seen);
        rows[id].boxed = seen[id] ? 2 : 1;
    }
    return rows[id].boxed == 2;
}

bool holds_memory(int id) {
    TypeKind kind = type_info(id).kind;
    if (kind < TY_STRING) return false;
    if (kind <= TY_MAP || kind == TY_RESULT || is_boxed(id)) return true;
    if (!rows[id].memory) {
        // Every type that contains itself is boxed somewhere, so this ends.
        bool *seen = alloc(sizeof(bool) * (size_t)row_count);
        int *list = alloc(sizeof(int) * (size_t)row_count);
        int n = add_inside(id, list, 0, seen);
        bool memory = false;
        for (int i = 0; i < n; i++) memory = memory || holds_memory(list[i]);
        rows[id].memory = memory ? 2 : 1;
    }
    return rows[id].memory == 2;
}

// ---- Helpers ----

bool same(Str a, Str b) { return a.n == b.n && memcmp(a.p, b.p, (size_t)a.n) == 0; }

// A place is something with a name: a variable, or a field or item inside one.
bool is_place(Expr *e) {
    while (e->kind == E_FIELD || e->kind == E_INDEX) e = e->left;
    return e->kind == E_NAME;
}

Decl *find_decl(Program *program, DeclKind kind, Str name) {
    Decl *d = program->decls;
    while (d && !(d->kind == kind && same(d->name, name))) d = d->next;
    return d;
}

bool whole_literal(Expr *e, Str *digits) {
    bool negative = e->kind == E_UNARY && e->op == P_MINUS;
    if (negative) e = e->left;
    if (e->kind != E_LITERAL || e->op != T_INT) return false;
    char *s = alloc((size_t)e->text.n + 2);
    int n = 0;
    if (negative) s[n++] = '-';
    for (int i = 0; i < e->text.n; i++)
        if (e->text.p[i] != '_') s[n++] = e->text.p[i];
    *digits = (Str){s, n};
    return true;
}
