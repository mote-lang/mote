int half(int n)
    requires n % 2 == 0         //! broken-requires
{ return n / 2; }
void main() { print(half(3)); }
