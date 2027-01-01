import lib/boxes;

public List<T> twice<T>(T x) {
    List<T> list = [copy(ref x), x];
    if (boxes.total(ref list, 0) != 2) { stop("two items"); }
    return list;
}
