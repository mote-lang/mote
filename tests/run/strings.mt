// std/strings, the part of the library for text.
import std/strings;

void show(Option<int> at) {
    switch (at) {
        case Some(i) -> { print(i); }
        case None -> { print("none"); }
    }
}

void showAll(ref List<String> parts) { print("[" + join(ref parts, "|") + "] " + toString(parts.length)); }

void main() {
    print(strings.contains("héllo", "él"));             //> true
    print(strings.contains("hello", "x"));              //> false
    print(strings.contains("", ""));                    //> true
    print(strings.startsWith("héllo", "hé"));           //> true
    print(strings.startsWith("h", "hello"));            //> false
    print(strings.startsWith("éé", "abcd"));            //> false
    print(strings.startsWith("a", ""));                 //> true
    print(strings.endsWith("main.mt", ".mt"));          //> true
    print(strings.endsWith("mt", "main.mt"));           //> false
    print(strings.endsWith("né", "é"));                 //> true
    print(strings.endsWith("", ""));                    //> true

    show(strings.findFrom("éaéa", "a", 2));             //> 3
    show(strings.findFrom("éaéa", "a", 1));             //> 1
    show(strings.findFrom("abc", "a", 1));              //> none
    show(strings.findFrom("abc", "", 3));               //> 3
    show(strings.findFrom("abc", "", 4));               //> none
    show(strings.findLast("éaéa", "éa"));               //> 2
    show(strings.findLast("aaa", "aa"));                //> 1
    show(strings.findLast("abc", "x"));                 //> none
    show(strings.findLast("a", "abc"));                 //> none
    show(strings.findLast("éb", ""));                   //> 2

    print(strings.count("banana", "an"));               //> 2
    print(strings.count("aaa", "aa"));                  //> 1
    print(strings.count("", "a"));                      //> 0
    print(strings.replace("a-b-c", "-", "+é"));         //> a+éb+éc
    print("[" + strings.replace("aaa", "a", "") + "]"); //> []
    print(strings.replace("abc", "x", "y"));            //> abc
    print(strings.repeat("ab", 3) + strings.repeat("x", 0));    //> ababab

    print(strings.upper("azAZ é{`@["));                 //> AZAZ é{`@[
    print(strings.lower("azAZ É{`@["));                 //> azaz É{`@[

    print(strings.padStart("7", 3, "0"));               //> 007
    print(strings.padStart("1234", 3, "0"));            //> 1234
    print(strings.padStart("x", 6, "ab"));              //> ababax
    print(strings.padEnd("é", 3, ".") + "|");           //> é..|
    print(strings.padEnd("abc", -1, ".") + "|");        //> abc|

    print("[" + strings.trimStart(" \t\r\n é ") + "]"); //> [é ]
    print("[" + strings.trimEnd(" é \t\r\n ") + "]");   //> [ é]
    print("[" + strings.trimStart("  ") + strings.trimEnd("  ") + strings.trimEnd("") + "]");   //> []

    showAll(strings.lines("a\nb\r\n\nc"));              //> [a|b||c] 4
    showAll(strings.lines("a\n"));                      //> [a] 1
    showAll(strings.lines(""));                         //> [] 0
    showAll(strings.lines("\n"));                       //> [] 1
    showAll(strings.words("  one\ttwo\r\n three "));    //> [one|two|three] 3
    showAll(strings.words(" "));                        //> [] 0

    String text = strings.repeat("word ", 200000);      // large text has to be fast too
    print(strings.words(ref text).length);              //> 200000
    print(countBytes(strings.upper(ref text)));         //> 1000000
    print(countBytes(strings.replace(ref text, "word", "x")));      //> 400000
}
