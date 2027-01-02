// Operators on bits, and numbers written as `0xFF` and `0b1010`.

struct Flags { int bits; List<byte> bytes; }

int same(int x) { return x; }
long wide(long x) { return x; }

int seen(mut ref List<int> order, int x) {
    add(mut ref order, x);
    return x;
}

// The checksum that Ethernet, gzip and PNG use.
long crc32(ref List<byte> data) {
    mut long crc = 0xFFFFFFFF;
    for (byte b : data) {
        crc ^= b;
        for (int i = 0; i < 8; i++) {
            if (crc & 1 == 1) { crc = crc >> 1 ^ 0xEDB88320; } else { crc >>= 1; }
        }
    }
    return crc ^ 0xFFFFFFFF;
}

// Adds and multiplies would stop here, but the bits that do not fit are simply lost in a shift.
int mix(int seed) {
    mut int x = seed;
    x ^= x << 13;
    x ^= (x >> 17) & 0x7FFF;
    x ^= x << 5;
    return x;
}

void main() {
    print(toString(0xFF) + " " + toString(0Xff) + " " + toString(0b1010) + " " + toString(0xFF_FF));  //> 255 255 10 65535
    print(toString(0x7FFFFFFFFFFFFFFF) + " " + toString(-0x10) + " " + toString(0x0));  //> 9223372036854775807 -16 0
    byte small = 0xFF;
    double real = 0x10;
    print(toString(small) + " " + toString(real));      //> 255 16.0

    int a = same(12);
    int b = same(10);
    print(toString(a & b) + " " + toString(a | b) + " " + toString(a ^ b) + " " + toString(~a));    //> 8 14 6 -13
    print(toString(a & 0) + " " + toString(a | 0) + " " + toString(0 ^ a) + " " + toString(~-1));   //> 0 12 12 0
    print(toString(same(1) << 31) + " " + toString(same(1) << same(31)));       //> -2147483648 -2147483648
    print(toString(same(3) << 31) + " " + toString(same(-1) << 4));             //> -2147483648 -16
    print(toString(same(-16) >> 2) + " " + toString(same(-1) >> 31));           //> -4 -1
    print(toString(same(5) << 0) + " " + toString(same(5) >> 0));               //> 5 5
    print(toString(wide(1) << 63));                     //> -9223372036854775808
    print(toString(wide(1) << same(40)));               //> 1099511627776
    print(toString(wide(-1) >> 63));                    //> -1
    print(toString(wide(-1) & 0xFFFFFFFF));             //> 4294967295
    print(toString(wide(0x123456789ABCDEF) ^ 0x7000000000000001));      //> 8152436061464415726
    print(toString(same(-1) & wide(0xFF00000000)));     //> 1095216660480
    print(toString(1 << toInt(3)));                     //> 8

    // A `byte` becomes an `int`, as in other operators. In `<<=` it stays a `byte`.
    print(toString(small << 4) + " " + toString(~small) + " " + toString(small & 0x0F));    //> 4080 -256 15
    mut byte shifted = 0xFF;
    shifted <<= 4;
    print(toString(shifted));                           //> 240
    shifted >>= 5;
    shifted |= 0x80;
    shifted ^= 1;
    shifted &= 0xFE;
    print(toString(shifted));                           //> 134

    mut Flags f = Flags { bits: 1, bytes: [1, 2, 3] };
    f.bits <<= 31;
    f.bits >>= 30;
    f.bytes[1] <<= 7;
    f.bytes[2] |= 0x80;
    print(toString(f.bits) + " " + toString(f.bytes[1]) + " " + toString(f.bytes[2]));      //> -2 0 131
    mut int twice = same(3);
    twice <<= twice;
    print(toString(twice));                             //> 24

    // From tight to loose: `+`, then `<<`, `&`, `^`, `|`, and then comparisons.
    print(toString(1 + 1 << 2) + " " + toString(6 & 3 ^ 1 | 8) + " " + toString(1 | 6 & 3));       //> 8 11 3
    print(toString(64 >> 1 >> 2) + " " + toString(1 << 2 + 1));                 //> 8 8
    print(toString(a & 4 == 4) + " " + toString(a & 1 != 0 || b > 3 && b >> 1 > 4));        //> true true
    List<List<int>> nested = [[1 >> 0], [4>>1]];
    List<List<List<int>>> deeper = [[[1]]];
    print(toString(nested[1][0]) + " " + toString(deeper.length));              //> 2 1

    mut List<int> order = [];
    int result = seen(mut ref order, 1) << seen(mut ref order, 2) | seen(mut ref order, 3);
    print(toString(result) + " " + toString(order[0]) + toString(order[1]) + toString(order[2]));   //> 7 123

    print(toString(crc32(toBytes("123456789"))));         //> 3421780262
    mut int x = 1;
    for (int i = 0; i < 1000; i++) { x = mix(x); }
    print(toString(x));                                 //> 269958183
}
