int twice(int x) {
    return x * 2;               //! overflow
}
void main() {
    print(twice(1_000_000_000));    //> 2000000000
    print(twice(1_100_000_000));
}
