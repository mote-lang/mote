T at<T>(ref List<T> items, int i) {
    return copy(ref items[i]);                  //! bad-index
}
void main() {
    print(at([1, 2], 1));                       //> 2
    print(at(["a", "b"], 2));
}
