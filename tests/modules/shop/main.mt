// Everything that one file can use of another.
import shop/prices;
import shop/color;

struct Item { int x; }                          // not the same type as `prices.Item`

long total(ref List<prices.Item> items) { return 1000 + prices.total(ref items); }

prices.Item second(prices.Item item) { return prices.Item { name: item.name + "2", cents: item.cents, paint: color.Color.Blue }; }

void main() {
    mut List<prices.Item> items = [prices.Item { name: "pen", cents: 250, paint: color.Color.Red }];
    print(prices.total(ref items));                             //> 250
    print(total(ref items));                                    //> 1250
    add(mut ref items, second(copy(ref items[0])));
    print(prices.total(ref items));                             //> 500
    for (ref prices.Item item : items) {
        print(item.name + " " + color.name(copy(ref item.paint)));        //> pen red
    }                                                           //> pen2 other
    prices.raise(mut ref items, 10);
    prices.Item last = orStop(removeLast(mut ref items), "there are two");
    print(last.cents);                                          //> 260
    print(Item { x: 7 }.x);                                     //> 7
    switch (prices.find(ref items, "pen")) {
        case Found(i, item) -> { print(item.name + toString(i)); }      //> pen0
        case Missing -> { print("missing"); }
    }
    prices.Answer none = prices.Answer.Missing;
    switch (ref none) {
        case Found(i, item) -> { }
        case Missing -> { print("missing"); }                   //> missing
    }
    print(prices.split("a-b"));                                 //> 2
    print(split("a-b", "-").length);                            //> 2
    mut Map<String, prices.Item> all = Map {};
    put(mut ref all, "x", last);
    print(all.length);                                          //> 1
}
