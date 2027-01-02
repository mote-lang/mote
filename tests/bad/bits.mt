void main() {
    int x = 6;
    long w = 6;
    mut double d = 2.5;
    mut boolean yes = true;
    mut byte small = 1;
    mut int n = 1;
    print(toString(x & d));                     //! wrong-operands
    print(toString(d | 1));                     //! wrong-operands
    print(toString(d << 1));                    //! wrong-operands
    print(toString(~d));                        //! wrong-operands
    print(toString(~yes));                      //! wrong-operands
    print(toString(yes & yes));                 //! wrong-operands
    print("a" ^ "b");                           //! wrong-operands
    d &= 1;                                     //! wrong-operands
    d <<= 1;                                    //! wrong-operands
    yes |= true;                                //! wrong-operands
    print(toString(x << 32));                   //! bad-shift
    print(toString(x >> -1));                   //! bad-shift
    print(toString(w << 64));                   //! bad-shift
    small <<= 8;                                //! bad-shift
    print(toString(x << w));                    //! type-mismatch
    n &= w;                                     //! type-mismatch
    small = small & 1;                          //! type-mismatch
    int big = 0xFFFFFFFF;                       //! does-not-fit
}
