// More functions for any type: lending to change, maps, contracts and functions that call each other.

void fillAll<T>(mut ref List<T> items, ref T v) {
    for (mut ref T x : items) { set(mut ref x, copy(ref v)); }
    items[0] = copy(ref v);
}
void set<T>(mut ref T x, T v) { x = v; }
T swapOut<T>(mut ref T place, mut T v) {
    T old = copy(ref place);
    place = v;
    v = old;
    return v;
}
T pick<T>(Option<T> o, T other) ensures case2(ref result) {
    switch (o) { case Some(x) -> { return x; } case None -> { return other; } }
}
boolean case2<T>(ref T x) { List<T> a = [copy(ref x)]; return a.length == 1; }
int countOf<key T>(ref Map<T, int> m, ref T k) {
    switch (ref m[k]) { case Some(n) -> { return n; } case None -> { return 0; } }
}
Map<T, int> counts<key T>(List<T> items) {
    mut Map<T, int> m = Map {};
    for (T x : items) {
        int n = countOf(ref m, ref x);
        if (has(ref m, ref x)) { remove(mut ref m, ref x); }
        put(mut ref m, x, n + 1);
    }
    return m;
}
Option<Option<T>> deep<T>(T x) { return Some(Some(x)); }
T first<T>(List<T> a) requires a.length > 0 {
    mut List<T> b = a;
    while (b.length > 1) { T gone = orStop(removeLast(mut ref b), "x"); }
    for (T x : b) { return x; }
    stop("none");
}
T even<T>(T x, int n) { if (n == 0) { return x; } return odd(x, n - 1); }
T odd<T>(T x, int n) { T y = x; return even(y, n - 1); }
void main() {
    mut List<byte> b = [1, 2, 3];
    byte nine = 9;
    fillAll(mut ref b, ref nine);
    print(b[0] + b[2]);
    mut List<List<String>> l = [["a"], ["b", "c"]];
    fillAll(mut ref l, ["z", "y"]);
    print(ref l[1][1]);
    mut double d = 1.5;
    print(swapOut(mut ref d, 2.5)); print(d);
    mut String s = "old";
    print(swapOut(mut ref s, "new")); print(ref s);
    print(pick(Some(3), 4)); Option<int> no = None; Option<String> nos = None; print(pick(no, 4)); print(pick(nos, "o"));
    print(countOf(counts([1, 2, 1, 1]), 1));
    print(countOf(counts(["a", "b", "a"]), "a"));
    print(countOf(counts([true, true]), true));
    switch (deep("q")) { case Some(o) -> { print(orStop(o, "x")); } case None -> { } }
    print(first([5, 6, 7])); print(first(["f", "g"])); print(first([[1, 2], [3]]).length);
    print(even("e", 10)); print(even(2.5, 10));
    Result<String> r = first([readOne(), readOne()]);
    switch (r) { case Ok(x) -> { print(ref x); } case Fail(m) -> { print("fail " + m); } }
}
Result<String> readOne() { return Fail("no"); }

//> 18
//> y
//> 1.5
//> 2.5
//> old
//> new
//> 3
//> 4
//> o
//> 3
//> 2
//> 2
//> q
//> 5
//> f
//> 2
//> e
//> 2.5
//> fail no
