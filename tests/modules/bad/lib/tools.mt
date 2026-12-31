struct Hidden { int x; }

public enum Shape { Square, Flat(int side) }

public struct Open { Hidden inside; }                           //! private-type

public List<Hidden> all() { return []; }                        //! private-type

int secret() { return 1; }

public int double2(int x) { return x * 2; }

public void take(Shape s) { print(missing); }                   //! unknown-name

int secret() { return 2; }                                      //! repeated-name
