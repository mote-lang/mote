void main() {
    string n = "x";                             //! habit-type-name
    Integer o = 5;                              //! habit-type-name
    HashMap<String, bool> q = Map {};           //! habit-type-name habit-type-name
    String r = 'x';                             //! habit-single-quote
    int s = first.unwrap();                     //! habit-method
    int t = first ?? 0;                         //! habit-unwrap
    int u = first!;                             //! habit-unwrap
    /* a comment */ int v = 1;                  //! habit-block-comment
    int w = switch (a) { default -> { } };      //! statement-as-value
    int y = 1, z = 2;                           //! one-variable
    int aa;                                     //! no-starting-value
    int bb = 1 >>> 2;                           //! bad-operator
    return 0                                    //! missing-semicolon
}
