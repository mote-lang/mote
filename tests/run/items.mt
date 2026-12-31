// Structs, lists, borrows and both kinds of loop.
struct Item {
    String name;
    long cents;
    int count;
}

struct Folder {
    String name;
    List<Folder> folders;
    Map<String, long> files;
}

long total(ref List<Item> items) {
    mut long sum = 0;
    for (ref Item item : items) {
        sum += item.cents * item.count;
    }
    return sum;
}

void addOne(mut ref int n) {
    n += 1;
}

void sort(mut ref List<Item> items) {
    for (int i = 1; i < items.length; i++) {
        mut int j = i;
        while (j > 0 && items[j - 1].name > items[j].name) {
            swap(mut ref items, j - 1, j);
            j -= 1;
        }
    }
}

void main() {
    mut List<Item> items = [];
    add(mut ref items, Item { name: "pen", cents: 250, count: 2 });
    add(mut ref items, Item { name: "book", cents: 1_200, count: 1 });
    long total = total(ref items);          // a variable may share a function's name
    print(total);                           //> 1700
    sort(mut ref items);
    for (int i = items.length - 1; i >= 0; i--) {
        print(ref items[i].name);
    }
    //> pen
    //> book
    for (long i = 0; i < 100; i += 10) {
        if (i == 50) { break; } else if (i == 20) { continue; } else { print(i); }
    }
    //> 0
    //> 10
    //> 30
    //> 40
    mut int n = -2147483648;
    addOne(mut ref n);
    items[0].count = 3;
    for (Item item : items) {
        print(item.name + "\t\"" + toString(item.count) + "\"\\");
    }
    //> book	"3"\
    //> pen	"2"\
    boolean odd = !(n % 2 == 0) || false;
    double half = -0.5 * 2;
}
