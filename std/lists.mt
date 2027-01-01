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
