// How a function for any type is not written.

<T> void reverse(mut ref List<T> items) { }                         //! habit-type-parameters
void bound<T extends Item>(ref T x) { }                             //! habit-bound
void bound2<T: Ord>(ref T x) { }                                    //! habit-bound
void small<t>(int x) { }                                            //! name-small
void builtin<String>(int x) { }                                     //! reserved-name
void empty<>(int x) { }                                             //! unexpected
void both<T, T>(ref T x) { }                                        //! repeated-name
void main<T>() { }                                                  //! bad-main
void many<A, B, C, D, E, F, G, H, I>() { }                          //! too-many-types
struct Box<T> { T value; }                                          //! not-supported
enum Tree<T> { Leaf }                                               //! not-supported

void calls() {
    first<String>(ref words);                                       //! habit-type-arguments
    int x = first<int>(ref words);                                  //! habit-type-arguments
    List<List<int>> y = make<List<int>>();                          //! habit-type-arguments
    boolean fine = count < Limit;
}
