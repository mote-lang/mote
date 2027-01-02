#include <stdio.h>
#include <stdlib.h>

typedef struct Tree { struct Tree *left, *right; } Tree;

static Tree *make(int depth) {
    if (depth == 0) return NULL;
    Tree *t = malloc(sizeof *t);
    t->left = make(depth - 1);
    t->right = make(depth - 1);
    return t;
}

static int nodes(const Tree *t) { return t ? 1 + nodes(t->left) + nodes(t->right) : 0; }

static void drop(Tree *t) {
    if (!t) return;
    drop(t->left);
    drop(t->right);
    free(t);
}

int main(void) {
    int total = 0;
    for (int i = 0; i < 20; i++) {
        Tree *t = make(18);
        total += nodes(t);
        drop(t);
    }
    printf("%d\n", total);
}
