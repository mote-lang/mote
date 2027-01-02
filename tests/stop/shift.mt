int places(int x) { return x; }

void main() {
    print(toString(1 << places(31)));            //> -2147483648
    print(toString(toLong(1) << places(63)));    //> -9223372036854775808
    mut int x = 1;
    x >>= places(0);
    x <<= places(32);           //! bad-shift
}
