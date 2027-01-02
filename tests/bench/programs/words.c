#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// C has no map, so this has a small one of its own.
typedef struct { char *text; int count; } Word;
static Word *table;
static size_t size = 1024, used;

static Word *spot(Word *t, size_t n, const char *s) {
    unsigned long h = 14695981039346656037UL;
    for (const char *p = s; *p; p++) h = (h ^ (unsigned char)*p) * 1099511628211UL;
    size_t i = h & (n - 1);
    while (t[i].text && strcmp(t[i].text, s)) i = (i + 1) & (n - 1);
    return &t[i];
}

static int before(const void *x, const void *y) {
    const Word *a = x, *b = y;
    if (a->count != b->count) return a->count > b->count ? -1 : 1;
    return strcmp(a->text, b->text);
}

int main(void) {
    char word[256];
    table = calloc(size, sizeof *table);
    while (scanf("%255s", word) == 1) {
        Word *w = spot(table, size, word);
        if (!w->text) {
            w->text = strdup(word);
            used++;
        }
        w->count++;
        if (used * 2 > size) {
            Word *bigger = calloc(size * 2, sizeof *bigger);
            for (size_t i = 0; i < size; i++)
                if (table[i].text) *spot(bigger, size * 2, table[i].text) = table[i];
            free(table);
            table = bigger;
            size *= 2;
        }
    }
    size_t n = 0;
    for (size_t i = 0; i < size; i++)
        if (table[i].text) table[n++] = table[i];
    qsort(table, n, sizeof *table, before);
    for (size_t i = 0; i < 10 && i < n; i++) printf("%s %d\n", table[i].text, table[i].count);
    printf("%zu\n", n);
}
