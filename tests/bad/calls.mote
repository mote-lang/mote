struct Item { String name; }

void read(ref Item item) { }
void change(mut ref Item item) { }
void takes(Item item, mut int n) { }

void main() {
    mut Item item = Item { name: "pen", };      //! trailing-comma
    mut List<Item> items = [];
    read(item);                                 //! missing-mark
    read(mut ref item);                         //! wrong-mark
    read(ref Item { name: "x" });               //! ref-not-needed
    read(Item { name: "x" });
    read(ref items[0]);
    change(item);                               //! missing-mark
    change(ref item);                           //! missing-mark
    change(Item { name: "x" });                 //! needs-variable
    change(mut ref Item { name: "x" });         //! needs-variable
    takes(ref item, 1);                         //! wrong-mark
    takes(item);                                //! wrong-argument-count
    takes(copy(ref item), 1, 2);                //! wrong-argument-count
    add(items, item);                           //! missing-mark
    add(ref mut items, item);                   //! borrow-spelling
    print(mut ref item.name);                   //! wrong-mark
    print(ref item.name);
    missing(1);                                 //! unknown-function
    Item other = Item { name: ref item.name };  //! stored-borrow
    ref Item lent = ref items[0];               //! stored-borrow
    Item lent = ref items[0];                   //! stored-borrow
    read(&item);                                //! borrow-spelling
}
