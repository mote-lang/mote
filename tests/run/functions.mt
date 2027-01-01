// Functions that are given to functions.

import std/lists;

struct Item { String name; int cents; }

boolean cheaper(ref Item a, ref Item b) { return a.cents < b.cents; }
boolean byName(ref Item a, ref Item b) { return a.name < b.name; }
boolean larger(ref int a, ref int b) { return a > b; }
boolean tens(ref int a, ref int b) { return a / 10 < b / 10; }
boolean shorter(ref String a, ref String b) { return countChars(ref a) < countChars(ref b); }

List<B> change<A, B>(ref List<A> items, B with(ref A x)) {
    mut List<B> out = [];
    for (ref A x : items) { add(mut ref out, with(ref x)); }
    return out;
}
String nameOf(ref Item item) { return copy(ref item.name); }
int centsOf(ref Item item) { return item.cents; }

// Without any `T`.
int apply(int times, int start, int step(int x)) {
    mut int x = start;
    for (int i = 0; i < times; i++) { x = step(x); }
    return x;
}
int twice(int x) { return x * 2; }
int next(mut int x) { x += 1; return x; }

// Several, and passed on under other names.
A both<A>(A x, A first(A x), A second(A x)) { return second(first(x)); }
A swapped<A>(A x, A second(A x), A first(A x)) { return both(x, first, second); }
String exclaim(String s) { return s + "!"; }
String ask(String s) { return s + "?"; }

void visit<T>(ref List<T> items, mut ref List<String> out, void see(ref T x, mut ref List<String> out)) {
    for (ref T x : items) { see(ref x, mut ref out); }
}
void note(ref Item item, mut ref List<String> out) { add(mut ref out, item.name + "."); }

boolean inOrder<T>(ref List<T> items, boolean before(ref T a, ref T b)) {
    for (int i = 1; i < items.length; i++) {
        if (before(ref items[i], ref items[i - 1])) { return false; }
    }
    return true;
}
int middle<T>(ref List<T> items, boolean before(ref T a, ref T b))
    requires inOrder(ref items, before)
    ensures result < items.length || items.length == 0
{ return items.length / 2; }

void say(int x) { print(x); }
void times(int n, void act(int x)) { for (int i = 0; i < n; i++) { act(i); } }

int compare(int before, int after) { return before - after; }

void main() {
    mut List<Item> items = [
        Item { name: "pen", cents: 250 }, Item { name: "book", cents: 1200 }, Item { name: "ink", cents: 90 }
    ];
    lists.sortBy(mut ref items, cheaper);
    print(join(change(ref items, nameOf), " "));                //> ink pen book
    lists.sortBy(mut ref items, byName);
    print(join(change(ref items, nameOf), " "));                //> book ink pen
    print(change(ref items, centsOf)[1]);                       //> 90
    mut List<int> numbers = [];
    mut long x = 7;
    for (int i = 0; i < 1000; i++) {
        x = (x * 1103 + 12345) % 10007;
        add(mut ref numbers, toInt(x % 500));
    }
    mut List<int> sorted = copy(ref numbers);
    sort(mut ref sorted);
    lists.reverse(mut ref sorted);
    lists.sortBy(mut ref numbers, larger);
    mut int wrong = 0;
    for (int i = 0; i < numbers.length; i++) { if (numbers[i] != sorted[i]) { wrong += 1; } }
    print(wrong);                                               //> 0
    mut List<int> kept = [31, 12, 35, 11, 19, 30, 5, 1, 39, 14, 2, 33];
    lists.sortBy(mut ref kept, tens);
    print(join(change(ref kept, text), " "));                   //> 5 1 2 12 11 19 14 31 35 30 39 33
    mut List<String> words = ["three", "a", "to"];
    lists.sortBy(mut ref words, shorter);
    print(join(ref words, " "));                                //> a to three
    print(apply(10, 1, twice));                                 //> 1024
    print(apply(10, 1, next));                                  //> 11
    print(both("a", exclaim, ask));                             //> a!?
    print(swapped("a", exclaim, ask));                          //> a?!
    print(swapped(5, next, twice));                             //> 11
    mut List<String> out = [];
    visit(ref items, mut ref out, note);
    print(join(ref out, ""));                                   //> book.ink.pen.
    print(middle(ref items, byName));                           //> 1
    times(2, say);
    //> 0
    //> 1
    print(compare(5, 3));                                       //> 2
}
String text(ref int n) { return toString(n); }
