import java.util.List;                          //! bad-import

int counter = 0;                                //! global-variable

class Item { }                                  //! habit-class

struct Point {
    int x,                                      //! missing-semicolon
    mut int y;                                  //! field-mark
};                                              //! loose-semicolon

function add(a, b) { return a + b; }            //! habit-function

public static void run() { }                    //! habit-modifier

helper() { }                                    //! no-return-type

void main(List<String> args) {                  //! bad-main
    mut List<int> items = [];
    items.toUpperCase();                        //! habit-method
    items.add(1);                               //! habit-method
    int a = items.get(0) + items.size();        //! habit-method
    Item i = new Item("pen");                   //! habit-new
    int[] b = [1];                              //! habit-array
    let c = 5;                                  //! habit-var
    var d = 5;                                  //! habit-var
    mut int e = 0;
    e++;                                        //! habit-increment
    ++e;                                        //! habit-increment
    for (let i = 0; i < 3; i++) { }             //! habit-var
    for (mut int i = 0; i < 3; i++) { }         //! bad-counter
    for (int i : 0..3) { }                      //! habit-range
    for (int x of items) { }                    //! bad-for
    for (;;) { }                                //! bad-for
    for (int i = 0; i < 3; i = i + 1) { }       //! bad-step
    for (int i = 0; i < 3; i++) { i += 1; }     //! counter-changed
    int f = a > 1 ? 2 : 3;                      //! habit-ternary
    Map<String, int> g = new HashMap<>();       //! habit-new
    Map<String, int> h = Map<String, int> {};   //! habit-type-arguments
    Option<int> k = null;                       //! habit-null
    try { run(); } catch (Error e) { }          //! habit-exception
    int l = (int) 2.5;                          //! habit-cast
    int m = 2.5 as int;                         //! habit-cast
    if (a === 1) { }                            //! habit-triple-equals
    if (a = 1) { }                              //! assignment-in-expression
    if (a == 1) print(a);                       //! missing-braces
}
