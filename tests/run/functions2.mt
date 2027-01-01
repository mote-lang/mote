// Given functions in unusual places: in contracts, in functions that call themselves, and with results.
int apply(int x, int step(int x)) { return step(x); }
int deeper(int n, int step(int x)) { if (n == 0) { return step(0); } return deeper(n - 1, step) + apply(n, step); }
int one(int x) { return 1; }
T id<T>(T x) { return x; }
void later(ref List<String> l, void f(ref List<String> l)) { f(ref l); }
void p(ref List<String> l) { print(join(ref l, "-")); }
Result<int> tryIt(ref String s, Result<int> parse(ref String s)) { return Ok(parse(ref s)? + 1); }
Result<int> mine(ref String s) { return parseInt(ref s); }
int self(int x) { if (x == 0) { return 0; } return apply(x - 1, self) + 1; }
int noargs(int make()) { return make() + make(); }
int seven() { return 7; }
int sum(int step(int x)) ensures result == step(1) + step(2) { return step(1) + step(2); }
void main() {
    print(deeper(5, one));
    later(["a", "b"], p);
    switch (tryIt("4", mine)) { case Ok(x) -> { print(x); } case Fail(m) -> { } }
    print(self(10));
    print(noargs(seven));
    print(sum(self));
    print(apply(apply(3, one), self));
    if (apply(1, one) == 1 && id(true)) { print(id(id("x"))); }
}

//> 6
//> a-b
//> 5
//> 10
//> 14
//> 3
//> 1
//> x
