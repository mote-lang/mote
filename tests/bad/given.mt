// The contract is fine by itself, but not with this function.

int quiet(int x, int step(int x))
    requires step(x) > 0                                            //! contract-changes
{ return x; }
int show(int x) { print(x); return x; }

void main() { print(quiet(1, show)); }
