// Text and numbers.
void parsed(Result<double> r) {
    switch (r) {
        case Ok(x) -> { print(x); }
        case Fail(message) -> { print(ref message); }
    }
}

void main() {
    String s = "héllo, wörld ☃ 𝄞";
    print(countBytes(ref s));               //> 23
    print(countChars(ref s));               //> 16
    print(slice(ref s, 1, 5));              //> éllo
    print(slice(ref s, 13, 16));            //> ☃ 𝄞
    print(slice(ref s, 16, 16) == "");      //> true
    print(orElse(find(ref s, "wör"), -1));  //> 7
    print(orElse(find(ref s, "zzz"), -1));  //> -1
    print(orElse(find(ref s, ""), -1));     //> 0
    List<String> c = chars(ref s);
    print(c[1] + c[15] + toString(c.length));   //> é𝄞16
    print(join(split("a,,b", ","), "|"));   //> a||b
    print(split("", ",").length);           //> 1
    print("[" + trim("\t x y \r\n") + "]"); //> [x y]
    print("[" + trim("  ") + "]");          //> []
    print("Z" < "a" && "a" < "ab" && !("b" <= "a") && "é" > "z");   //> true
    print("tab\there \"quoted\" back\\slash ??/ ok");   //> tab	here "quoted" back\slash ??/ ok

    List<byte> bytes = toBytes("é");
    print(bytes[0]);                        //> 195
    print(orElse(ok(fromBytes(ref bytes)), "bad"));     //> é
    print(orElse(ok(fromBytes([200, 10])), "bad"));     //> bad

    print(0.1 + 0.2);                       //> 0.30000000000000004
    print(2.0);                             //> 2.0
    print(-0.5 * 2);                        //> -1.0
    print(toDouble(123456789012));          //> 123456789012.0
    print(1.0 / 3);                         //> 0.3333333333333333
    print(0.00001234);                      //> 0.00001234
    print(1.0 / 0);                         //> Infinity
    print(7.5 % 2);                         //> 1.5
    print(100000000000000000000000.0);      //> 100000000000000000000000.0
    parsed(parseDouble("2.50"));            //> 2.5
    parsed(parseDouble("-3"));              //> -3.0
    parsed(parseDouble("1e5"));             //> not a number
    parsed(parseDouble("5."));              //> not a number
    parsed(parseDouble(""));                //> not a number

    print(7 / 2);                           //> 3
    print(-7 / 2);                          //> -3
    print(-7 % 3);                          //> -1
    int least = -2147483648;
    print(least % -1);                      //> 0
    print(least);                           //> -2147483648
    long low = -9_223_372_036_854_775_808;
    print(low);                             //> -9223372036854775808
    print(toInt(-2.9));                     //> -2
    print(toByte(255));                     //> 255
    byte b = 200;
    print(b + b);                           //> 400
    long big = 3_000_000_000;
    print(big * 2 + least);                 //> 3852516352
    print(3_000_000_000 + 1);               //> 3000000001
    double mixed = 5;
    print(mixed);                           //> 5.0
    print(1 < 1.5);                         //> true
    switch (parseLong("-9223372036854775808")) {
        case Ok(x) -> { print(x); }         //> -9223372036854775808
        case Fail(message) -> { print(ref message); }
    }
    switch (parseInt("2147483648")) {
        case Ok(x) -> { print(x); }
        case Fail(message) -> { print(ref message); }   //> the number is out of range
    }
    switch ("b" + "") {
        case "a" -> { print(1); }
        case "b" -> { print(2); }           //> 2
        default -> { print(3); }
    }
    switch (least) {
        case -2147483648 -> { print("least"); }     //> least
        default -> { }
    }
    mut String out = "";
    for (int i = 0; i < 100_000; i++) { out += "ab"; }
    print(countBytes(ref out));             //> 200000
    print(out == out + "");                 //> true
}

Option<String> ok(Result<String> r) {
    switch (r) {
        case Ok(s) -> { return Some(s); }
        case Fail(message) -> { return None; }
    }
}
