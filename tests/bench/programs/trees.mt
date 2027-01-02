// Makes and frees 20 trees of 262,143 nodes, each node with memory of its own.
enum Tree {
    Leaf,
    Node(Tree left, Tree right),
}

Tree make(int depth) {
    if (depth == 0) { return Tree.Leaf; }
    return Tree.Node(make(depth - 1), make(depth - 1));
}

int nodes(ref Tree t) {
    switch (ref t) {
        case Leaf -> { return 0; }
        case Node(left, right) -> { return 1 + nodes(ref left) + nodes(ref right); }
    }
}

void main() {
    mut int total = 0;
    for (int i = 0; i < 20; i++) {
        Tree t = make(18);
        total += nodes(ref t);
    }
    print(total);
}
