// Enums that contain themselves, options, and maps of everything.
enum Tree { Leaf, Node(Tree left, long value, Tree right) }
enum Color { Red, Green, Blue }
struct Person { String name; Option<Person> friend; }
struct Nothing { }
struct Folder { List<Folder> folders; Map<String, long> files; }

Tree put(Tree t, long value) {              // replaces the built-in `put`
    switch (t) {
        case Leaf -> { return Tree.Node(Tree.Leaf, value, Tree.Leaf); }
        case Node(left, v, right) -> {
            if (value < v) { return Tree.Node(put(left, value), v, right); }
            return Tree.Node(left, v, put(right, value));
        }
    }
}

void collect(ref Tree t, mut ref List<long> out) {
    switch (ref t) {
        case Leaf -> { }
        case Node(left, v, right) -> {
            collect(ref left, mut ref out);
            add(mut ref out, v);
            collect(ref right, mut ref out);
        }
    }
}

void doubled(mut ref Tree t) {
    switch (mut ref t) {
        case Leaf -> { }
        case Node(left, v, right) -> {
            v *= 2;
            doubled(mut ref left);
            if (v == 10) { right = Tree.Leaf; }
        }
    }
}

long depth(ref Folder f) {
    mut long most = 0;
    for (ref Folder inner : f.folders) {
        long d = depth(ref inner);
        if (d > most) { most = d; }
    }
    return most + 1;
}

String name(ref Color c) {
    if (c == Color.Red) { return "red"; }
    switch (ref c) {
        case Red -> { return "?"; }
        case Green -> { return "green"; }
        case Blue -> { return "blue"; }
    }
}

void main() {
    mut Tree t = Tree.Leaf;
    for (int x : [5, 2, 8, 1, 9]) {
        t = put(t, x);
    }
    Tree saved = copy(ref t);
    doubled(mut ref t);
    mut List<long> all = [];
    collect(ref t, mut ref all);
    collect(ref saved, mut ref all);
    mut String line = "";
    for (long x : all) { line += toString(x) + " "; }
    print(ref line);                        //> 2 4 10 1 2 5 8 9 

    Person ann = Person { name: "Ann", friend: Some(Person { name: "Bob", friend: None }) };
    switch (ref ann.friend) {
        case Some(p) -> { print(ref p.name); }      //> Bob
        case None -> { print("nobody"); }
    }
    Person twin = copy(ref ann);
    print(ref twin.name);                   //> Ann
    Nothing n = Nothing { };
    Nothing m = n;

    Folder f = Folder {
        folders: [Folder { folders: [], files: Map {} }, Folder {
            folders: [Folder { folders: [], files: Map {} }], files: Map {}
        }],
        files: Map {}
    };
    print(depth(ref f));                    //> 3
    List<Color> colors = [Color.Red, Color.Green, Color.Blue];
    for (ref Color c : colors) { print(name(ref c)); }
    //> red
    //> green
    //> blue
    print(colors[1] != Color.Green);        //> false

    Option<List<int>> some = Some([1, 2, 3]);
    List<int> list = orElse(some, []);
    print(list.length);                     //> 3
    Option<List<int>> nothing = None;
    print(orElse(nothing, [7]).length);     //> 1
    print(orStop(Some("inside"), "never")); //> inside
    switch (orFail(removeAny(), "empty")) {
        case Ok(s) -> { print(ref s); }
        case Fail(message) -> { print(ref message); }   //> empty
    }

    // A long chain must neither crash when it is freed, nor when it is moved.
    mut Tree chain = Tree.Leaf;
    for (int i = 0; i < 1_000_000; i++) {
        chain = Tree.Node(chain, i, Tree.Leaf);
    }
    print("done");                          //> done
}

Option<String> removeAny() {
    mut List<String> none = [];
    return removeLast(mut ref none);
}
