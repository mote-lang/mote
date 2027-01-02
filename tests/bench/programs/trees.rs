enum Tree {
    Leaf,
    Node(Box<Tree>, Box<Tree>),
}

fn make(depth: i32) -> Tree {
    if depth == 0 {
        return Tree::Leaf;
    }
    Tree::Node(Box::new(make(depth - 1)), Box::new(make(depth - 1)))
}

fn nodes(t: &Tree) -> i32 {
    match t {
        Tree::Leaf => 0,
        Tree::Node(left, right) => 1 + nodes(left) + nodes(right),
    }
}

fn main() {
    let mut total = 0;
    for _ in 0..20 {
        let t = make(18);
        total += nodes(&t);
    }
    println!("{total}");
}
