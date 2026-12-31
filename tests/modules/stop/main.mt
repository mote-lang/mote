import lib/deep;
import lib/other;

void main() {
    print(other.fine());                                        //> 1
    print(deep.item([1, 2], 2));
}
