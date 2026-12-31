import lib/tools;
import lib/more;

struct Box { tools.Hidden inside; }                             //! private-name

tools.Shape other(tools.Shpae s) { return s; }                  //! unknown-type

int lib(int more) { return more; }                              //! repeated-name

void main() {
    print(tools.secret());                                      //! private-name
    print(tools.duoble(2));                                     //! unknown-function
    print(tools.double2("a"));                                  //! type-mismatch
    print(tools.print("a"));                                    //! unknown-function
    print(helper());                                            //! unknown-function
    int tools = 1;                                              //! repeated-name
    tools.Shape a = tools.Shape.Round;                          //! unknown-case
    tools.Hidden b = tools.Hidden { x: 1 };                     //! private-name
    Shape c = tools.Shape.Square;                               //! unknown-type
    more.Size size = more.Size { w: 1 };                        //! missing-field
    tools.Shape d = more.wrong();                               //! type-mismatch
    tools.take(ref size);                                       //! wrong-mark
    print(more.Size { w: 1, h: 2 }.d);                          //! unknown-field
}
