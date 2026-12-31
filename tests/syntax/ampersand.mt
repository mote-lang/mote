void read(&List<int> a) { }
void change(&mut List<int> a) { }

void main() {
    mut List<int> a = [];
    read(&a);
    change(&mut a);
    read(ref a);                                //! borrow-spelling
    change(mut ref a);                          //! borrow-spelling
    change(mut &a);                             //! borrow-spelling
    read(a);                                    //! missing-mark
    int x = *a;                                 //! habit-dereference
}
