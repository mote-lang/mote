// Memory and error reporting.
#include "mote.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct Block {
    struct Block *next;
    max_align_t data[];
} Block;

static Block *blocks;
static size_t block_used, block_size;

void *alloc(size_t size) {
    size = (size + sizeof(max_align_t) - 1) / sizeof(max_align_t) * sizeof(max_align_t);
    size_t least = 64 * 1024;
#ifdef SEPARATE_BLOCKS // lets memory checkers see the end of every single allocation
    least = 0;
    block_size = block_used = 0;
#endif
    if (!blocks || block_size - block_used < size) {
        size_t wanted = size > least ? size : least;
        Block *b = calloc(1, sizeof(Block) + wanted);
        if (!b) {
            fprintf(stderr, "mote: out of memory\n");
            exit(2);
        }
        b->next = blocks;
        blocks = b;
        block_used = 0;
        block_size = wanted;
    }
    void *result = (char *)blocks->data + block_used;
    block_used += size;
    return result;
}

void free_all(void) {
    while (blocks) {
        Block *next = blocks->next;
        free(blocks);
        blocks = next;
    }
}

typedef struct {
    Pos pos, related;
    const char *code, *message, *fix;
    Str quoted, expected, found;
} Error;

static Error errors[MAX_ERRORS];
static int count;

static Str shorten(Str s) {
    if (s.n > 60) { // do not cut a character in half
        s.n = 60;
        while (s.n > 0 && ((unsigned char)s.p[s.n] & 0xC0) == 0x80) s.n--;
    }
    return s;
}

static void add(Error e) {
    if (count == MAX_ERRORS) return;
    for (int i = 0; i < count; i++) // one error for each place is enough
        if (errors[i].pos.line == e.pos.line && errors[i].pos.col == e.pos.col) return;
    errors[count++] = e;
}

void report_related(Pos pos, const char *code, const char *message, const char *fix, Str quoted,
                    Pos related) {
    add((Error){pos, related, code, message, fix, shorten(quoted), {0}, {0}});
}

void report_types(Pos pos, const char *code, const char *message, const char *fix, Str expected,
                  Str found) {
    add((Error){pos, {0, 0}, code, message, fix, {0}, shorten(expected), shorten(found)});
}

void report(Pos pos, const char *code, const char *message, const char *fix, Str quoted) {
    report_related(pos, code, message, fix, quoted, (Pos){0, 0});
}

int error_count(void) { return count; }

static int by_position(const void *a, const void *b) {
    const Error *x = a, *y = b;
    if (x->pos.line != y->pos.line) return x->pos.line < y->pos.line ? -1 : 1;
    return x->pos.col < y->pos.col ? -1 : x->pos.col > y->pos.col;
}

// Writes a JSON string. The text format uses it too, because it makes control characters harmless.
static void print_quoted(const char *p, int n) {
    putchar('"');
    for (int i = 0; i < n; i++) {
        unsigned char c = (unsigned char)p[i];
        if (c == '"' || c == '\\') printf("\\%c", c);
        else if (c < 0x20 || c == 0x7F) printf("\\u%04x", c);
        else putchar(c);
    }
    putchar('"');
}

static void print_field(const char *name, const char *text) {
    printf(", \"%s\": ", name);
    print_quoted(text, (int)strlen(text));
}

static void print_source(const char *name, Str text, bool json) {
    if (!text.n) return;
    printf(json ? ", \"%s\": " : "  %s: ", name);
    print_quoted(text.p, text.n);
    if (!json) printf("\n");
}

void print_errors(const char *file, bool json) {
    qsort(errors, (size_t)count, sizeof(Error), by_position);
    if (json) printf("{\"ok\": %s, \"errors\": [", count ? "false" : "true");
    for (int i = 0; i < count; i++) {
        Error *e = &errors[i];
        if (json) {
            printf("%s\n  {\"line\": %d, \"column\": %d", i ? "," : "", e->pos.line, e->pos.col);
            print_field("file", file);
            print_field("code", e->code);
            print_field("message", e->message);
            if (e->fix) print_field("fix", e->fix);
            print_source("quoted", e->quoted, true);
            print_source("expected", e->expected, true);
            print_source("found", e->found, true);
            if (e->related.line)
                printf(", \"related\": {\"line\": %d, \"column\": %d}", e->related.line,
                       e->related.col);
            printf("}");
        } else {
            printf("%s:%d:%d: error [%s]: %s\n", file, e->pos.line, e->pos.col, e->code,
                   e->message);
            print_source("source says", e->quoted, false);
            print_source("expected", e->expected, false);
            print_source("found", e->found, false);
            if (e->related.line)
                printf("  see also: line %d, column %d\n", e->related.line, e->related.col);
            if (e->fix) printf("  fix: %s\n", e->fix);
        }
    }
    if (json) printf("%s]}\n", count ? "\n" : "");
}
