import std/lists;

struct Item { String name; }

void main() {
    mut List<Item> items = [Item { name: "a" }, Item { name: "b" }, Item { name: "c" }];
    lists.reverse(mut ref items);
    for (ref Item item : items) { print(ref item.name); }
    //> c
    //> b
    //> a
    mut List<long> none = [];
    lists.reverse(mut ref none);
    print(none.length);                                         //> 0
    List<int> numbers = [3, 1, 3, 2, 1];
    List<String> words = ["pen", "ink", "pen"];
    print(orElse(lists.indexOf(ref numbers, 2), -1));           //> 3
    print(orElse(lists.indexOf(ref words, "ink"), -1));         //> 1
    print(orElse(lists.indexOf(ref words, "x"), -1));           //> -1
    print(lists.contains(ref numbers, 2));                      //> true
    print(lists.contains(ref words, ref items[0].name));        //> false
    for (int n : lists.unique(ref numbers)) { print(n); }
    //> 3
    //> 1
    //> 2
    print(join(lists.unique(ref words), " "));                  //> pen ink
}
