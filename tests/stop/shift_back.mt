int places(int x) { return x; }

void main() {
    long x = 1;
    print(toString(x >> places(-1)));           //! bad-shift
}
