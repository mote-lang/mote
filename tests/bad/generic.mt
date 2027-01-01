// Functions for any type: what they may not do, and calls that do not fit.

struct Item { String name; }

void reverse<T>(mut ref List<T> items) { swap(mut ref items, 0, items.length - 1); }
T same<T>(T x) { return x; }
List<T> none<T>() { return []; }
T either<T>(boolean first, T a, T b) {
    if (first) { return a; }
    return b;
}
boolean contains<key T>(ref List<T> items, ref T wanted) { return items.length > 0 && items[0] == wanted; }

// Inside, nothing is known about `T`.
boolean compare<T>(ref T a, ref T b) { return a == b; }             //! cannot-compare
boolean order<key T>(ref T a, ref T b) { return a < b; }            //! wrong-operands
T sum<T>(T a, T b) { return a + b; }                                //! wrong-operands
void show<T>(ref T x) { print(ref x); }                             //! type-mismatch
String text<T>(ref T x) { return toString(copy(ref x)); }           //! type-mismatch
void arrange<T>(mut ref List<T> items) { sort(mut ref items); }     //! cannot-sort
T zero<T>(ref T x) { return 0; }                                    //! type-mismatch
int field<T>(ref T x) { return x.length; }                          //! unknown-field
int choose<key T>(T x) { switch (x) { default -> { return 1; } } }  //! bad-switch
Map<T, int> counts<T>(ref T x) { stop("nothing"); }                 //! bad-key-type
boolean inner<T>(ref List<T> items, ref T x) { return contains(ref items, ref x); }     //! bad-key-type

// `T` is owned, whatever it is.
List<T> twice<T>(T x) { return [x, x]; }                            //! used-after-move
T part<T>(ref List<T> items) { return items[0]; }                   //! move-part
T lent<T>(ref T x) { return x; }                                    //! move-borrowed
void rounds<T>(List<T> items) {
    for (T x : items) { print(items.length); }                      //! used-after-move
}

// Declarations.
void unused<T>(int x) { }                                           //! needs-type
void taken<Item>(ref Item x) { }                                    //! repeated-name
void other(ref T x) { }                                             //! unknown-type
T outside(int x) { T y = x; return y; }                             //! unknown-type

void main() {
    mut List<int> numbers = [1];
    mut List<Item> items = [];
    reverse(mut ref main);                                          //! unknown-name
    mut int n = 1;
    reverse(mut ref n);                                             //! type-mismatch
    String text = same(5);                                          //! type-mismatch
    int mixed = either(true, 1, "a");                               //! type-mismatch
    print(none().length);                                           //! needs-type
    none();                                                         //! needs-type
    int list = none();                                              //! type-mismatch
    List<int> fine = none();
    Item item = Item { name: "x" };
    print(contains(ref items, ref item));                           //! bad-key-type
    print(contains([1.5], 2.5));                                    //! bad-key-type
    print(contains(ref numbers, "a"));                              //! type-mismatch
    Item moved = same(item);
    print(ref item.name);                                           //! used-after-move
    reverse(ref numbers);                                           //! missing-mark
}
