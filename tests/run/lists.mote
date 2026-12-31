// Lists, loops and contracts.
struct Pair { int key; String text; }

void sort(mut ref List<Pair> pairs)
    ensures sorted(ref pairs)
{
    for (int i = 1; i < pairs.length; i++) {
        mut int j = i;
        while (j > 0 && pairs[j - 1].key > pairs[j].key) {
            swap(mut ref pairs, j - 1, j);
            j -= 1;
        }
    }
}

boolean sorted(ref List<Pair> pairs) {
    for (int i = 1; i < pairs.length; i++) {
        if (pairs[i - 1].key > pairs[i].key) { return false; }
    }
    return true;
}

int divideUp(int a, int b)
    requires a >= 0 && b > 0
    ensures toLong(result) * b >= a
    ensures (result - 1) * b < a
{
    if (a % b == 0) { return a / b; }
    return a / b + 1;
}

Option<int> indexOf(ref List<int> list, int wanted)
    ensures case Some(i) -> list[i] == wanted
    ensures case None -> !contains(ref list, wanted)
{
    for (int i = 0; i < list.length; i++) {
        if (list[i] == wanted) { return Some(i); }
    }
    return None;
}

boolean contains(ref List<int> list, int wanted) {
    for (int x : list) {
        if (x == wanted) { return true; }
    }
    return false;
}

void main() {
    mut List<Pair> pairs = [];
    for (int k : [3, 1, 2]) { add(mut ref pairs, Pair { key: k, text: "p" + toString(k) }); }
    sort(mut ref pairs);
    Pair first = removeAt(mut ref pairs, 0);
    insert(mut ref pairs, 2, first);
    insert(mut ref pairs, 0, Pair { key: 9, text: "p" + "9" });
    for (ref Pair p : pairs) { print(ref p.text); }
    //> p9
    //> p2
    //> p3
    //> p1
    print(divideUp(7, 2));                      //> 4
    print(orElse(indexOf([4, 5, 6], 6), -1));   //> 2
    print(orElse(indexOf([4, 5, 6], 7), -1));   //> -1

    mut List<List<int>> grid = [];
    for (int y = 0; y < 3; y++) {
        mut List<int> row = [];
        for (int x = 0; x < 3; x++) { add(mut ref row, x * y); }
        add(mut ref grid, row);
    }
    grid[2][2] += 10;
    print(grid[2][2]);                          //> 14
    swap(mut ref grid, 0, 2);
    print(grid[0][1]);                          //> 2

    mut int rounds = 0;
    for (int i = 0; i < 10; i += 3) {
        if (i == 3) { continue; }
        rounds += 1;
    }
    print(rounds);                              //> 3
    for (long i = 3; i > 0; i--) { print(i); }
    //> 3
    //> 2
    //> 1
    while (true) {
        rounds -= 1;
        while (rounds > 100) { break; }
        if (rounds == 0) { break; } else if (rounds == 1) { continue; } else { rounds -= 0; }
    }
    // A counting loop does not borrow, so the list may change.
    mut List<int> grows = [1];
    for (int i = 0; i < grows.length; i++) {
        if (grows.length < 5) { add(mut ref grows, i); }
    }
    print(grows.length);                        //> 5
    print(orStop(removeLast(mut ref grows), "never"));  //> 3
}
