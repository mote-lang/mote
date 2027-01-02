enum lower { Red }                              //! name-small
struct Pair<T> { int a; }                       //! not-supported

void main() {
    int Big = 1;                                //! name-capital
    int _x = 1;                                 //! bad-name
    int a = 007;                                //! bad-number
    int b = 0xFG;                               //! bad-number
    int bb = 0b12;                              //! bad-number
    int bc = 0x;                                //! bad-number
    int bd = 0xF_;                              //! bad-number
    long be = 0x8000000000000000;               //! bad-number
    double c = 1e9;                             //! bad-number
    long d = 9_223_372_036_854_775_809;         //! bad-number
    int e = 1__0;                               //! bad-number
    String f = "a\q";                           //! bad-escape
    String g = "open;                           //! unfinished-text
    int h = 1 # 2;                              //! bad-character
    int default = 1;                            //! reserved-name
    int i = 1 < 2 < 3;                          //! chained-comparison
    print(1) = 2;                               //! bad-assignment
    void nested() { }                           //! nested-function
    int inner() { return 1; }                   //! nested-function
    { int j = 1; }                              //! loose-block
    print(1);                                   //! missing-brace