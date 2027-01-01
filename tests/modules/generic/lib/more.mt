import lib/boxes;

public List<T> twice<T>(T x) {
    List<T> list = [copy(ref x), x];
    if (boxes.total(ref list, 0) != 2) { stop("two items"); }
    return list;
}

// The item that comes first.
public T pick<T>(ref List<T> items, boolean before(ref T a, ref T b)) {
    mut int best = 0;
    for (int i = 1; i < items.length; i++) {
        if (before(ref items[i], ref items[best])) { best = i; }
    }
    return copy(ref items[best]);
}
