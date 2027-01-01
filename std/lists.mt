// Functions for lists of any type that are not built in. Positions count from 0.

// Puts the items in the opposite order.
public void reverse<T>(mut ref List<T> items) {
    for (int i = 0; i < items.length / 2; i++) { swap(mut ref items, i, items.length - 1 - i); }
}

// Where the first item is that equals `wanted`.
public Option<int> indexOf<key T>(ref List<T> items, ref T wanted) {
    for (int i = 0; i < items.length; i++) {
        if (items[i] == wanted) { return Some(i); }
    }
    return None;
}

public boolean contains<key T>(ref List<T> items, ref T wanted) {
    for (ref T item : items) {
        if (item == wanted) { return true; }
    }
    return false;
}

// A new list with the first of all items that are equal, in the same order.
public List<T> unique<key T>(ref List<T> items) {
    mut Map<T, boolean> seen = Map {};
    for (ref T item : items) {
        if (!has(ref seen, ref item)) { put(mut ref seen, copy(ref item), true); }
    }
    return keys(ref seen);
}

// Puts the items in order. `before` says whether `a` must come before `b`. Items that are equal keep their order.
public void sortBy<T>(mut ref List<T> items, boolean before(ref T a, ref T b)) {
    if (items.length <= 8) {
        for (int i = 1; i < items.length; i++) {
            mut int k = i;
            while (k > 0 && before(ref items[k], ref items[k - 1])) {
                swap(mut ref items, k, k - 1);
                k -= 1;
            }
        }
        return;
    }
    // Sorts both halves, and then always takes the later one of their two last items.
    int half = items.length / 2;
    mut List<T> right = [];
    while (right.length < half) { add(mut ref right, last(mut ref items)); }
    reverse(mut ref right);
    sortBy(mut ref items, before);
    sortBy(mut ref right, before);
    mut List<T> sorted = [];
    while (items.length > 0 && right.length > 0) {
        if (before(ref right[right.length - 1], ref items[items.length - 1])) {
            add(mut ref sorted, last(mut ref items));
        } else {
            add(mut ref sorted, last(mut ref right));
        }
    }
    while (right.length > 0) { add(mut ref sorted, last(mut ref right)); }
    while (sorted.length > 0) { add(mut ref items, last(mut ref sorted)); }
}

T last<T>(mut ref List<T> items) { return orStop(removeLast(mut ref items), "the list is not empty"); }
