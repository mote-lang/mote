// Since stage 2
struct Item { int n; }
void sorting(ref List<int> lent) {
    mut List<Item> items = [];
    sort(mut ref items);                    //! cannot-sort
    mut List<boolean> flags = [];
    sort(mut ref flags);                    //! cannot-sort
    List<int> fixed = [1];
    sort(mut ref fixed);                    //! not-mutable
    sort(mut ref lent);                     //! not-mutable
    mut int n = 1;
    sort(mut ref n);                        //! type-mismatch
    mut List<int> list = [2, 1];
    sort(ref list);                         //! missing-mark
    sort([2, 1]);                           //! needs-variable
    writeBytes(ref list);                   //! type-mismatch
    sort(mut ref list, 1);                  //! wrong-argument-count
}
void main() { }
