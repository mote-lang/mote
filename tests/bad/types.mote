struct Loop { Inner inner; }                    //! infinite-struct
struct Inner { int x; Loop loop; }              //! infinite-struct
struct Fine { List<Fine> list; Option<Fine> option; }
struct Item { String name; int count; }
struct Item { int other; }                      //! repeated-name
struct Twice { int a; long a; }                 //! repeated-name
struct Unknown { Itme item; }                   //! unknown-type
struct Keys { Map<double, int> a; Map<Item, int> b; }   //! bad-key-type //! bad-key-type
enum Color { Red, Green, Red }                  //! repeated-name
enum Shape { Dot, Circle(double r) }

int f(int a, int a) { return 1; }               //! repeated-name
void f() { }                                    //! repeated-name

int missing(boolean b) {                        //! missing-return
    if (b) { return 1; }
}
int stops(boolean b) {
    if (b) { stop("x"); } else { return 1; }
}
int forever() { while (true) { } }
int notForever() { while (true) { break; } }    //! missing-return
Result<void> noOk() { }                         //! missing-return

void numbers(long l, double d, byte b, int i) {
    int a = l;                                  //! type-mismatch
    long c = i + b;
    double e = i;
    double g = l;                               //! type-mismatch
    double h = d + l;                           //! mixed-numbers
    double k = d + 5_000_000_000;
    byte m = 256;                               //! does-not-fit
    byte n = b + 1;                             //! type-mismatch
    int o = 3_000_000_000;                      //! does-not-fit
    int p = 1.5;                                //! type-mismatch
    double q = 9_007_199_254_740_993;           //! does-not-fit
    long r = -9_223_372_036_854_775_808;
    long s = 9_223_372_036_854_775_808;         //! bad-number
    mut byte t = 1;
    t += 1;
    t += i;                                     //! type-mismatch
    boolean u = i;                              //! type-mismatch
    if (i) { }                                  //! type-mismatch
    boolean v = !i;                             //! type-mismatch
    int w = -true;                              //! wrong-operands
    boolean x = i == true;                      //! wrong-operands
    boolean y = true < false;                   //! wrong-operands
    String z = "n" + i;                         //! mixed-text
}
void main() { }
