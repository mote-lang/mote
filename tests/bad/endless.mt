// The types of these calls would never end.

int grow<T>(T x, int n) {
    if (n == 0) { return 0; }
    return grow([x], n - 1);                                        //! too-many-types
}

void main() { print(grow(1, 5)); }
