enum Payment { Cash, Card(String number), }
enum Shape { Dot(), Some }                      //! empty-case //! reserved-name

void f(ref Payment p, int n) {
    switch (ref p) {
        case Cash -> { break; }                 //! break-in-switch
        case Payment.Card(number) -> { }        //! bad-pattern
    }
    while (true) {
        switch (n) {
            case 1 -> { if (n > 1) { break; } } //! break-in-switch
            case 2 -> { continue; }
            default -> { for (int i = 0; i < 1; i++) { break; } }
        }
    }
    switch (n) {                                //! bad-default
        case 1 -> { }
    }
    switch (ref p) {
        case Cash -> { }
        default -> { }                          //! bad-default
    }
    switch (n) {
        case 1: print(1);                       //! bad-arm
        default: print(2);
    }
    switch (n) {
        case 1 -> print(1);                     //! missing-braces
        default -> { }
    }
    switch (ref p) {
        case Card(String number) -> { }         //! bad-pattern
    }
    switch (n) {
        case 1, 2 -> { }                        //! bad-pattern
        default -> { }
    }
    continue;                                   //! outside-loop
    print(1);
}
