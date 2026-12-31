// Enums, switch, Option, Result, maps and contracts.
enum Color { Red, Green }

enum Expr {
    Number(int value),
    Add(Expr left, Expr right),
}

int value(ref Expr e) {
    switch (ref e) {
        case Number(n) -> { return n; }
        case Add(left, right) -> { return value(ref left) + value(ref right); }
    }
}

Option<int> indexOf(ref List<int> list, int wanted)
    requires list.length > 0 && (wanted >= 0)
    ensures case Some(i) -> list[i] == wanted
    ensures case None -> !contains(ref list, wanted)
{
    for (int i = 0; i < list.length; i++) {
        if (list[i] == wanted) {
            return Some(i);
        }
    }
    return None;
}

boolean contains(ref List<int> list, int wanted) {
    for (int x : list) {
        if (x == wanted) { return true; }
    }
    return false;
}

void count(mut ref Map<String, int> counts, ref String word) {
    switch (mut ref counts[word]) {
        case Some(n) -> { n += 1; }
        case None -> { put(mut ref counts, copy(ref word), 1); }
    }
}

Color opposite(Color c)
    ensures result == Color.Red || result == Color.Green
{
    if (c == Color.Red) { return Color.Green; }
    return Color.Red;
}

// A program may declare its own function with the name of a built-in one.
int find(int a, int b) { return a + b; }

Result<void> main() {
    mut Map<String, int> counts = Map {};
    count(mut ref counts, "pen");
    int pens = orElse(get(ref counts, "pen"), 0);
    print(pens);                            //> 1
    Expr e = Expr.Add(Expr.Number(1), Expr.Number(find(1, 1)));
    print(value(ref e));                    //> 3
    int x = parseInt(trim(split("1, 2", ",")[1]))? - 2;
    switch (x) {
        case -1 -> { print("minus one"); }
        case 0 -> {
            while (true) {
                break;                      // the loop is nearer than the switch
            }
        }
        default -> { stop("cannot happen"); }
    }
    print("last");                          //> last
    int none = orFail(get(ref counts, "cup"), "no cups")?;  //! failed
    print(none);
    return Ok();
}
