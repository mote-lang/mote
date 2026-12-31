Option<int> first(ref List<int> list)
    ensures case None -> list.length == 0       //! broken-ensures
{ return None; }
void main() { print(orElse(first([1]), 0)); }
