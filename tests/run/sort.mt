// Since stage 2
struct Box { List<String> names; }

String show(ref List<int> list) {
    mut List<String> parts = [];
    for (int n : list) { add(mut ref parts, toString(n)); }
    return join(ref parts, " ");
}

void main() {
    mut List<int> numbers = [3, -1, 2147483647, 0, -2147483648, 3];
    sort(mut ref numbers);
    print(show(ref numbers));               //> -2147483648 -1 0 3 3 2147483647
    mut List<int> none = [];
    sort(mut ref none);
    print(none.length);                     //> 0
    mut List<long> big = [9223372036854775807, -9223372036854775808, 0];
    sort(mut ref big);
    print(big[0]);                          //> -9223372036854775808
    print(big[2]);                          //> 9223372036854775807
    mut List<byte> bytes = [200, 0, 100];
    sort(mut ref bytes);
    print(bytes[2]);                        //> 200
    double zero = 0.0;
    mut List<double> reals = [zero / zero, 1.5, 0.0, -zero, -1.0 / zero, 1.0 / zero];
    sort(mut ref reals);
    for (double d : reals) { print(d); }
    //> -Infinity
    //> -0.0
    //> 0.0
    //> 1.5
    //> Infinity
    //> NaN
    mut Box box = Box { names: ["pen", "", "é", "book", "pencil", "Zoo", "pen"] };
    sort(mut ref box.names);
    print(join(ref box.names, ","));        //> ,Zoo,book,pen,pen,pencil,é
    mut List<int> many = [];
    mut int x = 7;
    for (int i = 0; i < 100_000; i++) {
        x = toInt(toLong(x) * 48271 % 2147483647);
        add(mut ref many, x);
    }
    sort(mut ref many);
    mut boolean good = many.length == 100_000;
    for (int i = 1; i < many.length; i++) { good = good && many[i - 1] <= many[i]; }
    print(good);                            //> true
}
