// Functions that are given to functions: what does not fit.

struct Item { int cents; }

void sortBy<T>(mut ref List<T> items, boolean before(ref T a, ref T b)) { }
int apply(int x, int step(int x)) { return step(x); }
T run<T>(T x, T step(T x)) { return step(x); }

boolean cheaper(ref Item a, ref Item b) { return a.cents < b.cents; }
boolean owned(Item a, Item b) { return true; }
boolean three(ref Item a, ref Item b, int c) { return true; }
int number(ref Item a, ref Item b) { return 1; }
int half(int x) requires x % 2 == 0 { return x / 2; }
int show(int x) { print(x); return x; }
int plain(int x) { return x; }
long wide(int x) { return x; }

int wrongCall(int step(int x)) { return step("a"); }                //! type-mismatch
int wrongCount(int step(int x)) { return step(1, 2); }              //! wrong-argument-count
int stored(int step(int x)) { int y = step; return y; }             //! function-as-value
int shadow(int step(int x)) { int step = 1; return step; }          //! repeated-name //! function-as-value
int shadow2(int step, int step(int x)) { return 1; }                //! repeated-name
int inner<T>(ref List<T> items, boolean before(ref T a, ref T b)) { return before(ref items[0]); } //! wrong-argument-count
int unknown(int step(ref Missing x)) { return 1; }                  //! unknown-type
int quiet(int x, int step(int x)) requires step(x) > 0 { return x; }
int pure(int x) requires quiet(x, show) > 0 { return x; }           //! contract-changes

void main() {
    mut List<Item> items = [];
    sortBy(mut ref items, cheaper);
    sortBy(mut ref items, owned);                                   //! wrong-function
    sortBy(mut ref items, three);                                   //! wrong-function
    sortBy(mut ref items, number);                                  //! wrong-function
    sortBy(mut ref items, 5);                                       //! needs-function
    sortBy(mut ref items, cheaper(ref items[0], ref items[0]));     //! needs-function
    sortBy(mut ref items, ref cheaper);                             //! ref-not-needed
    sortBy(mut ref items, cheper);                                  //! unknown-function
    print(apply(1, half));                                          //! cannot-pass
    print(apply(1, sortBy));                                        //! cannot-pass
    print(apply(1, toInt));                                         //! unknown-function
    print(apply(1, wide));                                          //! wrong-function
    print(run("a", plain));                                         //! wrong-function
    print(apply(1));                                                //! wrong-argument-count
    int f = plain;                                                  //! unknown-name
}
