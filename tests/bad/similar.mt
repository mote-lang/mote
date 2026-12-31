// Since stage 2
// A name after the second kind of mark is the similar name that the error on that line suggests.
struct Item { String name; long cents; }
enum Payment { Cash, Card(String number) }
int total(int price) { return price; }
Itm wrong() { stop("never"); }              //! unknown-type //~ Item
void names(int count) {
    print(cuont);                           //! unknown-name //~ count
    print(x);                               //! unknown-name
    print(completely);                      //! unknown-name
    printn("a");                            //! unknown-function //~ print
    print(totl(1));                         //! unknown-function //~ total
    print(calculate(1));                    //! unknown-function
    Item item = Item { nam: "a", name: "b", cents: 1 };         //! unknown-field //~ name
    print(item.cent);                       //! unknown-field //~ cents
    Payment p = Payment.Crad("1");          //! unknown-case //~ Card
    switch (ref p) {                        //! missing-case
        case Cahs -> { }                    //! unknown-case //~ Cash
        case Card(n) -> { }
    }
    Payment q = Paymant.Cash;               //! unknown-type //~ Payment
    Item r = Items { name: "a", cents: 1 }; //! unknown-type //~ Item
}
void main() { }
