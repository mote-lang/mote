// The functions and types here have the same names as some in the program and some built-in ones.
import shop/color;

public struct Item { String name; int cents; color.Color paint; }

public enum Answer { Found(int at, Item item), Missing }

public long total(ref List<Item> items) {
    mut long sum = 0;
    for (ref Item item : items) { sum += rounded(item.cents); }
    return sum;
}

long rounded(long cents) requires cents >= 0 { return cents; }

public void raise(mut ref List<Item> items, int by) {
    for (mut ref Item item : items) { item.cents += by; }
}

public Answer find(ref List<Item> items, ref String name) {
    for (int i = 0; i < items.length; i++) {
        if (items[i].name == name) { return Answer.Found(i, copy(ref items[i])); }
    }
    return Answer.Missing;
}

// Not the built-in one, for this file only.
public int split(ref String s) { return countBytes(ref s) - 1; }

void main() { stop("only the program's own `main` runs"); }
