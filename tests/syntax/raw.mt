// Names that start with `$` reach raw memory. Only the runtime may use them, so nothing here may be accepted.

long $mine(long a) { return a; }                //! bad-character

void main() {
    long a = $load8(4_294_967_296);             //! bad-character
    String s = "text";
    print(s.$length);                           //! bad-character
}
