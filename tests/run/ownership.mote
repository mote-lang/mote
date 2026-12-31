// Moves, borrows, and freeing each value exactly once. The test also checks that nothing leaks.
struct Item { String name; List<int> sizes; }

String take(String s) { return s + "!"; }
int size(ref Item item) { return item.sizes.length; }
void grow(mut ref Item item) { add(mut ref item.sizes, item.sizes.length); }
void change(mut ref String s, int n) { s += toString(n); }
int next(mut ref int n) { n += 1; return n; }

String early(boolean stop_now, String kept) {
    String other = "other" + kept;
    for (int i = 0; i < 3; i++) {
        String inside = other + toString(i);
        if (stop_now && i == 1) {
            return inside;
        }
        if (i == 0) { continue; }
        String unused = inside;
    }
    return kept;
}

Result<String> both(ref String a, ref String b) {
    List<String> parts = [take("start"), readNumber(ref a)?, readNumber(ref b)?];
    return Ok(join(ref parts, "/"));
}

Result<String> readNumber(ref String s) {
    int n = parseInt(ref s)?;
    return Ok("n" + toString(n));
}

void show(Result<String> r) {
    switch (r) {
        case Ok(text) -> { print(ref text); }
        case Fail(message) -> { print("failed: " + message); }
    }
}

void main() {
    String a = "ab" + "c";
    String b = a;
    print(take(b));                                 //> abc!
    mut Item item = Item { sizes: [1, 2], name: "pen" + "cil" };
    grow(mut ref item);
    print(size(ref item));                          //> 3
    change(mut ref item.name, item.sizes.length);
    print(ref item.name);                           //> pencil3
    Item other = copy(ref item);
    item.name = "new" + item.name;
    item.sizes = [];
    print(ref other.name);                          //> pencil3
    print(other.sizes.length + item.sizes.length);  //> 3
    print(ref item.name);                           //> newpencil3
    print(early(true, "x" + "y"));                  //> otherxy1
    print(early(false, "x" + "y"));                 //> xy

    // moved on only one branch
    String maybe = "may" + "be";
    if (item.sizes.length == 0) {
        print(take(maybe));                         //> maybe!
    }
    mut String again = "one" + "";
    print(take(again));                             //> one!
    again = "two" + "";
    print(ref again);                               //> two
    again = take(again);
    print(ref again);                               //> two!
    again += again;
    print(ref again);                               //> two!two!

    show(both("1", "2"));                           //> start!/n1/n2
    show(both("1", "x"));                           //> failed: not a whole number
    show(both("99999999999", "2"));                 //> failed: the number is out of range

    // left to right
    mut int n = 1;
    print(n + next(mut ref n) * 10 + n);            //> 23
    List<int> order = [next(mut ref n), n, next(mut ref n)];
    for (int x : order) { print(x); }
    //> 3
    //> 3
    //> 4
    mut List<int> list = [5, 6, 7];
    list[next(mut ref n) - 5] = n;
    print(list[0]);                                 //> 5
    add(mut ref list, list.length);
    print(list[3]);                                 //> 3

    mut List<String> words = ["b" + "", "a" + "", "c" + ""];
    for (mut ref String w : words) { w += "."; }
    for (String w : words) {
        if (w == "a.") { continue; }
        print(take(w));
    }
    //> b.!
    //> c.!
    for (String w : ["x" + "1", "x" + "2", "x" + "3"]) {
        if (w == "x2") { break; }
        print(ref w);                               //> x1
    }
    boolean t = "a" + "b" == "ab" && take("x") == "x!" || take("never") == "";
    print(t);                                       //> true
    print(toString(!t) + take(split("p q", " ")[1] + ""));  //> falseq!
}
