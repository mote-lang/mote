// Functions for any type. Each runs with numbers, which are copied, and with values that own memory.

struct Item { String name; int cents; }
enum Color { Red, Green }

void reverse<T>(mut ref List<T> items) {
    for (int i = 0; i < items.length / 2; i++) { swap(mut ref items, i, items.length - 1 - i); }
}

Option<T> last<T>(ref List<T> items) {
    if (items.length == 0) { return None; }
    return Some(copy(ref items[items.length - 1]));
}

// Takes the list apart.
List<List<T>> each<T>(List<T> items) {
    mut List<List<T>> all = [];
    for (T x : items) { add(mut ref all, [x]); }
    return all;
}

// Leaves in the middle of taking a list apart, so the rest must be freed.
Option<T> second<T>(List<T> items) {
    mut int n = 0;
    for (T x : items) {
        n += 1;
        if (n == 1) { continue; }
        return Some(x);
    }
    return None;
}

// Gives a new list to the variable whose list is being taken apart.
int rounds<T>(List<T> given, T more) {
    mut List<T> items = given;
    mut int n = 0;
    for (T x : items) {
        items = [copy(ref more), copy(ref more)];
        n += 1;
    }
    return n * 100;
}

int indexOf<key T>(ref List<T> items, ref T wanted)
    requires items.length < 1000
    ensures result < items.length
{
    for (int i = 0; i < items.length; i++) {
        if (items[i] == wanted) { return i; }
    }
    return -1;
}

boolean differ<key T>(T a, T b) { return a != b; }

List<T> unique<key T>(ref List<T> items) {
    mut Map<T, boolean> seen = Map {};
    mut List<T> out = [];
    for (ref T x : items) {
        if (has(ref seen, ref x)) { continue; }
        put(mut ref seen, copy(ref x), true);
        add(mut ref out, copy(ref x));
    }
    return out;
}

Map<K, List<V>> group<key K, V>(List<K> names, List<V> values) {
    mut Map<K, List<V>> groups = Map {};
    mut List<V> rest = values;
    reverse(mut ref rest);
    for (K name : names) {
        V value = orStop(removeLast(mut ref rest), "as many values as names");
        switch (mut ref groups[name]) {
            case Some(group) -> { add(mut ref group, value); }
            case None -> { put(mut ref groups, name, [value]); }
        }
    }
    return groups;
}

T either<T>(boolean first, T a, T b) {
    if (first) { return a; }
    return b;
}

void replace<T>(mut ref T place, T value) { place = value; }

T firstOr<T>(ref List<T> items, T other) {
    Option<T> found = last(ref items);
    return orElse(found, other);
}

Result<T> only<T>(List<T> items) {
    if (items.length != 1) { return Fail("not one item"); }
    mut List<T> all = items;
    return Ok(removeAt(mut ref all, 0));
}

Result<T> onlyTwice<T>(List<T> items) {
    T x = only(items)?;
    T y = only([copy(ref x)])?;
    return Ok(y);
}

List<T> none<T>() { return []; }

// Calls itself with other types, and ends.
int depth<T>(ref T x, int n) {
    if (n == 0) { return 0; }
    return 1 + depth(ref x, n - 1);
}

int sizes<A, B>(ref List<A> a, ref List<B> b, int n) {
    if (n == 0) { return a.length * 10 + b.length; }
    return sizes(ref b, ref a, n - 1);
}

List<T> doubled<T>(T x) {
    T other = copy(ref x);
    mut List<T> list = [x];
    insert(mut ref list, 0, other);
    return list;
}

// `key` is a word like any other outside `<` and `>`.
int key(int key) { return key + 1; }

void main() {
    mut List<int> numbers = [1, 2, 3, 2];
    mut List<String> words = ["pen", "book", "pen"];
    mut List<Item> items = [Item { name: "pen", cents: 250 }, Item { name: "book", cents: 1200 }];
    reverse(mut ref numbers);
    reverse(mut ref words);
    reverse(mut ref items);
    print(numbers[0]);                                          //> 2
    print(ref items[0].name);                                   //> book
    print(orElse(last(ref numbers), 0));                        //> 1
    print(orElse(last(ref words), ""));                         //> pen
    print(orStop(last(ref items), "there are items").cents);    //> 250
    print(each([1, 2, 3]).length);                              //> 3
    print(each(copy(ref items))[1][0].cents);                   //> 250
    print(each(copy(ref words)).length);                        //> 3
    print(orElse(second([7, 8, 9]), 0));                        //> 8
    print(orElse(second(["a", "b", "c"]), ""));                 //> b
    print(rounds([1, 2, 3], 4));                                //> 300
    print(rounds([1.5], 4.5));                                  //> 100
    print(rounds(["a", "b"], "c"));                             //> 200
    print(indexOf(ref numbers, 3));                             //> 1
    print(indexOf(ref words, "book"));                          //> 1
    int wanted = 9;
    String word = "pen";
    print(indexOf(ref numbers, ref wanted));                    //> -1
    print(indexOf(ref words, ref word));                        //> 0
    print(indexOf([true, false], false));                       //> 1
    print(differ("a", "a"));                                    //> false
    print(differ(1, 2));                                        //> true
    print(unique(ref numbers).length);                          //> 3
    print(join(unique(ref words), " "));                        //> pen book
    print(unique([true, true]).length);                         //> 1
    Map<String, List<int>> groups = group(copy(ref words), [1, 2, 3]);
    switch (ref groups["pen"]) {
        case Some(group) -> { print(group[0] + group[1]); }     //> 4
        case None -> { }
    }
    Map<int, List<Item>> others = group([5], [Item { name: "ink", cents: 1 }]);
    print(others.length);                                       //> 1
    print(either(true, 1, 2));                                  //> 1
    print(either(false, "a", "b"));                             //> b
    Color color = either(true, Color.Green, Color.Red);
    print(color == Color.Green);                                //> true
    mut int number = 1;
    replace(mut ref number, 5);
    replace(mut ref items[0].name, "new");
    replace(mut ref items[1], Item { name: "x", cents: 3 });
    print(number);                                              //> 5
    print(items[0].name + items[1].name);                       //> newx
    List<String> nobody = [];
    print(firstOr(ref nobody, "nothing"));                      //> nothing
    switch (onlyTwice(["one"])) {
        case Ok(x) -> { print(ref x); }                         //> one
        case Fail(message) -> { }
    }
    switch (onlyTwice([1, 2])) {
        case Ok(x) -> { }
        case Fail(message) -> { print(ref message); }           //> not one item
    }
    mut List<Option<String>> empty = none();
    add(mut ref empty, Some("x"));
    print(empty.length);                                        //> 1
    print(sizes(ref numbers, ref words, 3));    //> 34
    print(depth(ref items, 3));                                 //> 3
    print(doubled([1]).length);                                 //> 2
    print(doubled(2.5)[1]);                                     //> 2.5
    long big = either(true, 5_000_000_000, 1);
    print(big);                                                 //> 5000000000
    long wide = either(false, 1, 2);
    print(wide);                                                //> 2
    Result<int> kept = either(true, parseInt("x"), Ok(1));
    switch (kept) {
        case Ok(x) -> { }
        case Fail(message) -> { print("failed"); }              //> failed
    }
    print(key(1));                                              //> 2
}
