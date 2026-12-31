void say() { print("x"); }                      //! no-main
int quiet() { say(); return 1; }
void eat(List<int> list) { }
boolean grow(mut ref List<int> list) { return true; }

int a(mut ref List<int> list, List<int> mine, mut int n)
    requires quiet() == 1                       //! contract-changes
    requires grow(mut ref list)                 //! contract-changes
    requires n                                  //! type-mismatch
    requires parseInt("1")? == 1                //! bad-contract
    requires list.length == result              //! unknown-name
    ensures result > 0 && mine.length > 0       //! used-after-move
    ensures case Some(x) -> x > 0               //! unknown-case
{
    eat(mine);
    return 1;
}
Option<int> b(int x)
    ensures case Some(x) -> true                //! repeated-name
    ensures case None(y) -> true                //! wrong-value-count
{ return None; }
