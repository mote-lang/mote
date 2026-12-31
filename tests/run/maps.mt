// Maps keep their order, and `switch` borrows what is inside.
struct Shelf { Map<String, List<String>> books; int added; }

void place(mut ref Shelf shelf, ref String topic, String title) {
    shelf.added += 1;
    switch (mut ref shelf.books[topic]) {
        case Some(titles) -> { add(mut ref titles, title); }
        case None -> { put(mut ref shelf.books, copy(ref topic), [title]); }
    }
}

void main() {
    mut Shelf shelf = Shelf { books: Map {}, added: 0 };
    place(mut ref shelf, "sea", "Moby" + "-Dick");
    place(mut ref shelf, "air", "Icarus");
    place(mut ref shelf, "sea", "Nemo");
    for (String topic : keys(ref shelf.books)) {
        print(topic + ": " + join(orStop(get(ref shelf.books, ref topic), "a key"), ", "));
    }
    //> sea: Moby-Dick, Nemo
    //> air: Icarus
    print(shelf.added);                             //> 3
    print(has(ref shelf.books, "air"));             //> true
    print(orStop(remove(mut ref shelf.books, "sea"), "a key").length);  //> 2
    print(has(ref shelf.books, "sea"));             //> false
    print(shelf.books.length);                      //> 1
    place(mut ref shelf, "sea", "Again");
    print(join(keys(ref shelf.books), " "));        //> air sea
    Map<String, List<String>> twin = copy(ref shelf.books);
    print(twin.length);                             //> 2

    mut Map<int, long> squares = Map {};
    for (int i = -500; i < 500; i++) { put(mut ref squares, i, toLong(i) * i); }
    for (int i = -500; i < 500; i += 2) {
        long old = orStop(remove(mut ref squares, i), "it is there");
        if (old != toLong(i) * i) { stop("wrong square"); }
    }
    for (int i = 0; i < 2000; i++) {
        put(mut ref squares, 7, i);
        switch (remove(mut ref squares, 7)) { case Some(x) -> { } case None -> { stop("lost"); } }
    }
    print(squares.length);                          //> 499
    mut long sum = 0;
    for (int k : keys(ref squares)) { sum += k; }
    print(sum);                                     //> -7
    switch (ref squares[8]) {
        case Some(x) -> { print(x); }
        case None -> { put(mut ref squares, 8, 64); }
    }
    print(orElse(get(ref squares, 8), 0));          //> 64
    mut Map<boolean, byte> flags = Map {};
    put(mut ref flags, true, 1);
    put(mut ref flags, true, 200);
    print(orElse(get(ref flags, true), 0));         //> 200
    print(orElse(get(ref flags, false), 0));        //> 0
    mut Map<byte, Map<long, String>> deep = Map {};
    put(mut ref deep, 255, Map {});
    switch (mut ref deep[255]) {
        case Some(inner) -> { put(mut ref inner, 9_000_000_000, "far" + ""); }
        case None -> { }
    }
    print(orStop(get(ref deep, 255), "x").length);  //> 1
}
