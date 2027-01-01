struct Hidden { int n; }

int helper(ref Hidden h) { return h.n; }

public int total<T>(ref List<T> items, int more) {
    Hidden h = Hidden { n: items.length };
    return helper(ref h) + more;
}

public void check<T>(ref List<T> items, int most)
    requires items.length >= most
{ }

public boolean smaller(ref int a, ref int b) { return a < b && helper(Hidden { n: 1 }) == 1; }
