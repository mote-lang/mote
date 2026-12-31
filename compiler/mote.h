// Shared types for the Mote front end: source text in, syntax tree and errors out.
#ifndef MOTE_H
#define MOTE_H

#include <stdbool.h>
#include <stddef.h>

#define MAX_SOURCE (1024 * 1024) // bytes
#define MAX_ERRORS 50
#define MAX_NEST 200   // brackets, blocks and prefixes inside each other
#define MAX_DEPTH 1000 // height of an expression tree, so later passes may recurse over it

typedef struct {
    const char *p;
    int n;
} Str;

typedef struct {
    int line, col; // from 1; columns count characters, not bytes
} Pos;

// ---- Memory: one region, freed when the compiler exits ----
void *alloc(size_t size); // zeroed; never returns NULL
void free_all(void);

// ---- Errors ----
// `message` and `fix` are always written by the compiler. Text from the source goes only into
// `quoted`, so that a hostile name or comment cannot pass as a message.
void report(Pos pos, const char *code, const char *message, const char *fix, Str quoted);
void report_related(Pos pos, const char *code, const char *message, const char *fix, Str quoted,
                    Pos related);
int error_count(void);
void print_errors(const char *file, bool json);

// ---- Tokens ----
// clang-format off
#define TOKENS(X) \
    X(T_EOF, "end of file") X(T_NAME, "name") X(T_TYPENAME, "type name") \
    X(T_INT, "whole number") X(T_DOUBLE, "number") X(T_TEXT, "text") \
    X(T_BAD, "a character already reported") \
    /* keywords */ \
    X(K_STRUCT, "struct") X(K_ENUM, "enum") X(K_VOID, "void") \
    X(K_INT, "int") X(K_LONG, "long") X(K_DOUBLE, "double") X(K_BYTE, "byte") \
    X(K_BOOLEAN, "boolean") X(K_MUT, "mut") X(K_REF, "ref") \
    X(K_IF, "if") X(K_ELSE, "else") X(K_SWITCH, "switch") X(K_CASE, "case") \
    X(K_DEFAULT, "default") X(K_FOR, "for") X(K_WHILE, "while") X(K_BREAK, "break") \
    X(K_CONTINUE, "continue") X(K_RETURN, "return") X(K_TRUE, "true") X(K_FALSE, "false") \
    X(K_REQUIRES, "requires") X(K_ENSURES, "ensures") \
    /* reserved words */ \
    X(R_CLASS, "class") X(R_INTERFACE, "interface") X(R_NEW, "new") X(R_THIS, "this") \
    X(R_NULL, "null") X(R_STATIC, "static") X(R_PUBLIC, "public") X(R_PRIVATE, "private") \
    X(R_VAR, "var") X(R_LET, "let") X(R_CONST, "const") X(R_FUNCTION, "function") X(R_FN, "fn") \
    X(R_TRY, "try") X(R_CATCH, "catch") X(R_THROW, "throw") X(R_IMPORT, "import") \
    X(R_MODULE, "module") X(R_SPAWN, "spawn") X(R_JOIN, "join") X(R_UNSAFE, "unsafe") \
    /* symbols, longest first */ \
    X(P_EQ3, "===") X(P_NE3, "!==") \
    X(P_ARROW, "->") X(P_FATARROW, "=>") X(P_EQ, "==") X(P_NE, "!=") X(P_LE, "<=") X(P_GE, ">=") \
    X(P_ANDAND, "&&") X(P_OROR, "||") X(P_PLUSEQ, "+=") X(P_MINUSEQ, "-=") X(P_STAREQ, "*=") \
    X(P_SLASHEQ, "/=") X(P_PERCENTEQ, "%=") X(P_INC, "++") X(P_DEC, "--") X(P_DOTDOT, "..") \
    X(P_COLON2, "::") X(P_QQ, "??") \
    X(P_LPAREN, "(") X(P_RPAREN, ")") X(P_LBRACE, "{") X(P_RBRACE, "}") X(P_LBRACKET, "[") \
    X(P_RBRACKET, "]") X(P_SEMI, ";") X(P_COMMA, ",") X(P_DOT, ".") X(P_COLON, ":") \
    X(P_ASSIGN, "=") X(P_LT, "<") X(P_GT, ">") X(P_PLUS, "+") X(P_MINUS, "-") X(P_STAR, "*") \
    X(P_SLASH, "/") X(P_PERCENT, "%") X(P_NOT, "!") X(P_QUESTION, "?") X(P_AMP, "&") \
    X(P_PIPE, "|")
// clang-format on

typedef enum {
#define X(id, text) id,
    TOKENS(X)
#undef X
        TOKEN_KINDS
} Kind;

typedef struct {
    Kind kind;
    Pos pos;
    Str text; // exactly as in the source; T_TEXT includes its quotes
} Token;

// Returns an array ending in T_EOF. The source must be valid UTF-8 followed by a zero byte.
Token *lex(const char *source, int length);
bool str_is(Str s, const char *text);
// Checks UTF-8 and zero bytes. On failure sets *pos.
bool valid_source(const char *source, int length, Pos *pos);

// ---- Syntax tree ----
typedef enum { BORROW_NONE, BORROW_REF, BORROW_MUT_REF, MUT_ONLY } Mark;

typedef struct Type {
    Kind kind; // a keyword such as K_INT or K_VOID, or T_TYPENAME
    Pos pos;
    Str name;
    struct Type *args[2];
} Type;

typedef enum {
    E_LITERAL, // text
    E_NAME,    // text
    E_CALL,    // text = function, items = arguments
    E_STRUCT,  // text = type, items = fields with names
    E_CASE,    // owner = enum or empty, text = case, items = values
    E_LIST,    // items
    E_FIELD,   // left, text
    E_INDEX,   // left, right
    E_TRY,     // left, written `left?`
    E_UNARY,   // op, left
    E_BINARY,  // op, left, right
} ExprKind;

typedef struct Expr {
    ExprKind kind;
    Kind op;
    Pos pos;
    Str text, owner;
    struct Expr *left, *right;
    struct Item *items;
    int depth;
} Expr;

typedef struct Item { // an argument, a field with its value, or a list item
    struct Item *next;
    Mark mark;
    Pos pos;
    Str name; // struct fields only
    Expr *value;
} Item;

typedef struct Name {
    struct Name *next;
    Pos pos;
    Str text;
} Name;

typedef enum {
    S_DECLARE,  // mark (MUT_ONLY or none), type, name, value
    S_ASSIGN,   // op, target, value
    S_EXPR,     // value
    S_IF,       // value, body, other (a block, or a single S_IF for `else if`)
    S_WHILE,    // value, body
    S_EACH,     // mark, type, name, value, body
    S_COUNT,    // type, name, value, condition, op (+= or -=), step, body
    S_SWITCH,   // mark, value, arms
    S_RETURN,   // value or NULL
    S_BREAK,
    S_CONTINUE,
} StmtKind;

typedef struct Stmt {
    struct Stmt *next;
    StmtKind kind;
    Kind op;
    Mark mark;
    Pos pos;
    Type *type;
    Str name;
    Expr *target, *value, *condition, *step; // step is NULL for ++ and --
    struct Stmt *body, *other;
    struct Arm *arms;
} Stmt;

typedef enum { ARM_CASE, ARM_LITERAL, ARM_DEFAULT } ArmKind;

typedef struct Arm {
    struct Arm *next;
    ArmKind kind;
    Pos pos;
    bool negative; // `case -1`
    Str text;
    Name *names;
    Stmt *body;
} Arm;

typedef struct Param { // also a struct field, or a value carried by an enum case
    struct Param *next;
    Mark mark;
    Pos pos;
    Type *type;
    Str name;
} Param;

typedef struct Contract {
    struct Contract *next;
    bool ensures;
    Pos pos;
    Str only_case; // `ensures case Some(i) -> ...`; empty if absent
    Name *names;
    Expr *value;
} Contract;

typedef struct EnumCase {
    struct EnumCase *next;
    Pos pos;
    Str name;
    Param *values;
} EnumCase;

typedef enum { D_STRUCT, D_ENUM, D_FUNCTION } DeclKind;

typedef struct Decl {
    struct Decl *next;
    DeclKind kind;
    Pos pos;
    Str name;
    Param *params; // or fields
    EnumCase *cases;
    Type *result;
    Contract *contracts;
    Stmt *body;
} Decl;

typedef struct Call { // every call in the program, so checks need not walk the tree
    struct Call *next;
    Expr *expr;
} Call;

typedef struct {
    Decl *decls;
    Call *calls;
} Program;

// `ampersand` selects the `&` / `&mut` spelling of a borrow. It exists only for part B of step 0.
Program *parse(Token *tokens, bool ampersand);

// Compares every call with the function it names: does it exist, are there the right number of
// arguments, and is `ref` or `mut ref` where it belongs?
void check_calls(Program *program, bool ampersand);

#endif
