struct Item { String name; List<int> sizes; }
struct Pair { Item a; Item b; }
enum Box { Empty, Full(Item item) }

void take(Item item) { }
void takeText(String s) { }
void both(mut ref List<int> a, ref List<int> b) { }
void read(ref List<int> a, ref List<int> b) { }
int grow(mut ref List<int> a) { return 0; }
void change(mut ref Item a, int n) { }

void moved(ref Item lent, boolean yes) {
    Item item = Item { name: "a", sizes: [] };
    take(item);
    take(item);                                 //! used-after-move
    print(item.sizes.length);                   //! used-after-move
    Item two = Item { name: "a", sizes: [] };
    if (yes) { take(two); }
    print(ref two.name);                        //! used-after-move
    take(lent);                                 //! move-borrowed
    Item three = Item { name: "a", sizes: [] };
    takeText(three.name);                       //! move-part
    String s = three.name;                      //! move-part
    List<int> sizes = copy(ref three.sizes);
    for (int i = 0; i < 2; i++) {
        take(three);                            //! moved-in-loop
    }
    Item four = Item { name: "a", sizes: [] };
    while (yes) {
        if (yes) { take(four); break; }
        print(ref four.name);
    }
    take(four);                                 //! used-after-move
    Item five = Item { name: "a", sizes: [] };
    if (yes) { take(five); return; }
    take(five);
    boolean b = yes && gone(sizes);
    print(sizes.length);                        //! used-after-move
    List<Item> list = [];
    for (Item x : list) { take(x); take(x); }   //! used-after-move
    print(list.length);                         //! used-after-move
    Box box = Box.Empty;
    switch (box) {
        case Empty -> { }
        case Full(x) -> { take(x); }
    }
    take(orStop(open(box), "x"));               //! used-after-move
}

boolean gone(List<int> list) { return true; }
Option<Item> open(Box box) { return None; }

void lent() {
    mut List<int> a = [1];
    both(mut ref a, ref a);                     //! still-lent
    both(mut ref a, ref [1]);                   //! ref-not-needed
    read(ref a, ref a);
    add(mut ref a, a.length);
    add(mut ref a, grow(mut ref a));            //! still-lent
    for (ref int x : a) { add(mut ref a, x); }  //! still-lent
    for (int x : a) { a = []; }                 //! still-lent
    for (mut ref int x : a) { print(a.length); }    //! still-lent
    a[grow(mut ref a)] = 1;                     //! still-lent
    a[0] = grow(mut ref a);                     //! still-lent
    int t = a.length + grow(mut ref a);
    mut List<List<int>> rows = [[1]];
    both(mut ref rows[0], ref rows[1]);         //! still-lent
    for (ref List<int> row : rows) { grow(mut ref rows[0]); }   //! still-lent
    mut Item item = Item { name: "a", sizes: [] };
    for (int n : item.sizes) { item.name += "x"; }
    for (int n : item.sizes) { change(mut ref item, n); }       //! still-lent
    mut Pair p = Pair { a: Item { name: "", sizes: [] }, b: Item { name: "", sizes: [] } };
    both(mut ref p.a.sizes, ref p.b.sizes);
    both(mut ref p.a.sizes, ref p.a.sizes);     //! still-lent
    mut Map<String, int> m = Map {};
    switch (mut ref m["a"]) {
        case Some(n) -> { n = 2; put(mut ref m, "b", 1); }      //! still-lent
        case None -> { put(mut ref m, "a", 1); }
    }
    mut String s = "";
    s += edit(mut ref s);                       //! still-lent
    boolean same = s == edit(mut ref s);        //! still-lent
    mut int n = 0;
    n += bump(mut ref n);                       //! still-lent
    n = bump(mut ref n);
}

int bump(mut ref int n) { n += 1; return n; }
String edit(mut ref String s) { s += "x"; return copy(ref s); }

void fixed(ref Item item, int n) {
    item.name = "x";                            //! not-mutable
    n = 2;                                      //! not-mutable
    add(mut ref item.sizes, 1);                 //! not-mutable
    List<int> a = [];
    add(mut ref a, 1);                          //! not-mutable
    a[0] = 1;                                   //! not-mutable
    mut List<int> b = [];
    b.length = 5;                               //! bad-assignment
    bump(mut ref b.length);                     //! bad-assignment
    for (ref Item x : [copy(ref item)]) { x.name = ""; }        //! not-mutable
    for (mut ref int x : b) { x = 1; }
    Box box = Box.Empty;
    switch (ref box) {
        case Empty -> { }
        case Full(x) -> { x.name = ""; take(x); }   //! not-mutable //! move-borrowed
    }
    switch (mut ref box) {                      //! not-mutable
        case Empty -> { }
        case Full(x) -> { x.name = ""; }
    }
}
void main() { }
