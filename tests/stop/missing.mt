void main() {
    Map<String, int> m = Map {};
    print(orStop(get(ref m, "a"), "no a"));     //! stop
}
