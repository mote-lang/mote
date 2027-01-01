// How a function is not given to another.

int marked(ref int step(int x)) { return 1; }                       //! ref-not-needed
int nested(int step(int f(int x))) { return 1; }                    //! unexpected
int twice(int step(int x), int step(int x)) { return 1; }           //! repeated-name
int nothing(void x) { return 1; }                                   //! bad-void
enum Kind { Case(int step(int x)) }                                 //! unexpected

void main() {
    apply(1, x => x + 1);                                           //! habit-lambda
}
