enum Color { Red, Green }
enum Shape { Dot, Circle(double r) }

void values(ref Map<String, int> m, Option<int> o, mut ref Map<String, int> change) {
    int a = m["x"];                             //! map-index
    change["x"] = 1;                            //! map-index
    Color c = Color.Blue;                       //! unknown-case
    Color d = Red;                              //! bad-case
    Colour e = Colour.Red;                      //! unknown-type //! unknown-type
    Shape s = Shape.Circle;                     //! wrong-value-count
    Shape t = Shape.Dot(1);                     //! wrong-value-count
    boolean same = s == t;                      //! cannot-compare
    print(orElse(None, 1));                     //! needs-type
    print([].length);                           //! needs-type
    int f = o;                                  //! type-mismatch
    Option<int> g = 5;                          //! type-mismatch
    List<int> h = [1, "2"];                     //! type-mismatch
    Map<String, int> i = Map { a: 1 };          //! bad-map
    add(mut ref change, 1);                     //! type-mismatch
    print(get(ref h, 1));                       //! type-mismatch
    int j = orElse(5, 6);                       //! type-mismatch
    String k = toString("x");                   //! type-mismatch
    long l = toLong("5");                       //! type-mismatch
    for (int x : 5) { }                         //! not-a-list
    for (String x : h) { }                      //! type-mismatch
    for (String x : m) { }                      //! move-borrowed
    for (ref String x : m) { }                  //! not-a-list
    print(join(["a"], 5));                      //! type-mismatch
}

void switches(ref Shape s, Color c, int n, Option<int> o, double d) {
    switch (ref s) {                            //! missing-case
        case Dot -> { }
    }
    switch (ref s) {
        case Dot(x) -> { }                      //! wrong-value-count
        case Circle -> { }                      //! wrong-value-count
        case Square -> { }                      //! unknown-case
        case Dot -> { }                         //! repeated-case
    }
    switch (c) {
        case 5 -> { }                           //! bad-pattern
        default -> { }                          //! bad-pattern
    }
    switch (n) {
        case 1 -> { }
        case "x" -> { }                         //! bad-pattern
        case 1 -> { }                           //! repeated-case
        case 5_000_000_000 -> { }               //! bad-pattern
        default -> { }
    }
    switch (ref n) { case 1 -> { } default -> { } }     //! ref-not-needed
    switch (d) { case 1 -> { } default -> { } }         //! bad-switch
    switch (ref parseInt("1")) {                //! ref-not-needed
        case Ok(x) -> { }
        case Fail(x) -> { }
    }
    switch (o) {
        case Some(n) -> { }                     //! repeated-name
        case None -> { }
    }
}
void main() { }
