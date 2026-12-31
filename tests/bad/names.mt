struct Item { String name; int count; }

void names() {
    int a = b;                                  //! unknown-name
    int a = 2;                                  //! repeated-name
    if (true) { int c = 1; }
    if (true) { int c = 2; }
    print(c);                                   //! unknown-name
    for (int a = 0; a < 1; a++) { }             //! repeated-name
    Item item = Item { name: "x" };             //! missing-field
    Item two = Item { name: "x", count: 1, size: 2 };   //! unknown-field
    Item three = Item { name: 5, count: "x" };  //! type-mismatch //! type-mismatch
    print(three.size);                          //! unknown-field
    print(ref three);                           //! type-mismatch
    print(three.name);                          //! missing-mark
    print(ref three.count);                     //! ref-not-needed
    String text = "x";
    print(text.length);                         //! habit-length
    int n = text[0];                            //! not-a-list
    Thing t = Thing { };                        //! unknown-type //! unknown-type
    void1();                                    //! unknown-function
    int v = print("x");                         //! no-value
    1 + 1;                                      //! unused-value
    parseInt("1");                              //! unused-result
    Result<int> r = parseInt("1");              //! unused-result
    int q = parseInt("1");                      //! type-mismatch
    int s = parseInt("1")?;                     //! bad-question
    return 1;                                   //! return-value
}

Result<int> questions(Option<int> o, int i) {
    int a = o?;                                 //! bad-question
    int b = i?;                                 //! bad-question
    return 5;                                   //! type-mismatch
}
Result<void> emptyReturn() { return; }          //! return-value
void main() { }
int half(int n) { return n / 2; }
void literalWithMark() { print(half(ref 3)); }  //! ref-not-needed
