int half(int n)
    requires n % 2 == 0
{ return n / 2; }
String join3(String a, ref String b, int c)
    requires c > 0
    requires half(c) > 0
{ return a + b + toString(c); }
void main() {
    String b = "b";
    print(join3("a", ref b, 4));        //> ab4
    print(join3("a" + b, ref b,
        half(                           //! broken-requires
            3)));                       // the line of the call counts, and not this one
}
