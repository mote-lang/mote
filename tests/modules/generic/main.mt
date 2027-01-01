// A function for any type in another file, which uses what only that file can see, for a type that only this one can.

import lib/boxes;
import lib/more;

struct Secret { String word; List<int> numbers; }

int helper(int n) { return n * 1000; }          // not the one that the other file means

void main() {
    mut List<Secret> secrets = [Secret { word: "x", numbers: [1, 2] }];
    print(boxes.total(ref secrets, 2));         //> 3
    print(boxes.total(["a", "b"], 2));          //> 4
    print(more.twice(Secret { word: "y", numbers: [] }).length);    //> 2
    print(helper(boxes.total([1.5], 1)));       //> 2000
    boxes.check(["a"], 1);
    boxes.check([1, 2],                         //! broken-requires
                5);                             // the line of the call
}
