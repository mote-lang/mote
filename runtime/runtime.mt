// The runtime of every Mote program, in Mote. The compiler reads it before the program itself, and puts
// only the functions that are used into the executable file.
//
// Names that start with `$` can be written only in this file. Those without a body here are operations
// that the compiler knows: raw memory, system calls, and arithmetic without checks. They use `long` for
// an address. NOTHING CHECKS THEM, so everything unsafe in Mote is in this one file.
//
// How values lie in memory, always with the first byte first:
//   String, List<T>    address 8, length 4, capacity 4. Capacity 0 means that the memory is not ours
//   Map<K, V>          entries 8, values 8, table 8, used 4, capacity 4, length 4, table size 4
//   one map entry      key 16, hash 8, live 8
// A value of all zero bytes is always valid and owns nothing. Moving a value leaves zeros behind.
//
// Global numbers, by position:
//   0 end of the stack    1 JSON messages       2 memory used         3 memory limit
//   4 output length       5 output buffer       6 queue               7 queue length
//   8 queue capacity      9 freeing now        10 next free byte     11 end of the free bytes
//  12 check memory       13 end of the input    14 names of the files
//  15 the first stack, with the arguments and the settings
//  16 to 95 lists of free blocks                128 to 143 the 128 ASCII characters

// ---- Calls of the system ----

// The number of a call, which every system has its own of.
long $number(long mac, long linux, long arm) {
    if ($arm()) { return arm; }
    if ($linux()) { return linux; }
    return mac;
}

// ---- Memory ----

long $pages(long size) {
    mut long flags = 4098;                  // private, and not from a file
    if ($linux()) { flags = 34; }
    long p = $system($number(197, 9, 222), 0, size, 3, flags, -1, 0);
    if (p < 4096 && p > -4096) {
        $stopWith(0, "out-of-memory", "There is no more memory.", 0);
    }
    return p;
}

// Blocks come in fixed sizes, so that a freed one fits the next request for that size.
long $blockSize(long size) {
    if (size <= 1024) { return (size + 15) / 16 * 16; }
    if (size > 1048576) { return (size + 4095) / 4096 * 4096; }
    mut long block = 2048;
    while (block < size) { block *= 2; }
    return block;
}

long $freeList(long block) {
    if (block <= 1024) { return $global(15) + block / 2; }      // 16, 32, ... use 16, 17, ...
    mut long at = $global(80);
    mut long size = 2048;
    while (size < block) {
        size *= 2;
        at += 8;
    }
    return at;
}

long $allocate(long wanted) {
    mut long size = wanted;
    if (size == 0) { size = 1; }
    long used = $load8($global(2)) + size;
    if (used > $load8($global(3))) {
        $stopWith(0, "out-of-memory", "The program used more memory than it may.", 0);
    }
    $store8($global(2), used);
    long block = $blockSize(size);
    if (block > 1048576) { return $pages(block); }
    long list = $freeList(block);
    long first = $load8(list);
    if (first != 0) {
        $store8(list, $load8(first));
        return first;
    }
    mut long p = $load8($global(10));
    if (p + block > $load8($global(11))) {
        p = $pages(4194304);
        $store8($global(11), p + 4194304);
    }
    $store8($global(10), p + block);
    return p;
}

void $free(long p, long wanted) {
    if (p == 0) { return; }
    mut long size = wanted;
    if (size == 0) { size = 1; }
    $store8($global(2), $load8($global(2)) - size);
    long block = $blockSize(size);
    if (block > 1048576) {
        long call = $number(73, 11, 215);
        $system(call, p, block, 0, 0, 0, 0);
        return;
    }
    if ($load8($global(12)) != 0) { $fill(p, 85, block); }      // makes a use of freed memory show up in tests
    long list = $freeList(block);
    $store8(p, $load8(list));
    $store8(list, p);
}

long $resize(long p, long old, long size) {
    if (old > 0 && $blockSize(old) == $blockSize(size)) {
        long used = $load8($global(2)) + size - old;
        if (used <= $load8($global(3))) {
            $store8($global(2), used);
            return p;
        }
    }
    long bigger = $allocate(size);
    $copy(bigger, p, old);
    if (old > 0) { $free(p, old); }
    return bigger;
}

long $grow(long capacity, long needed) {
    if (needed > 2147483647) { $stopWith(0, "too-large", "A text or a list grew too large.", 0); }
    mut long wanted = capacity * 2;
    if (wanted < 8) { wanted = 8; }
    if (wanted < needed) { wanted = needed; }
    if (wanted > 2147483647) { return 2147483647; }
    return wanted;
}

// Freed blocks wait here while a value is being freed, so that deeply nested data needs no deep calls.
// `drop` is the address of the function that frees one item, or 0. One place in the queue has 40 bytes.
void $dropBlock(long p, long count, long size, long bytes, long drop) {
    if (p == 0) { return; }
    if (drop == 0) {
        $free(p, bytes);
        return;
    }
    long length = $load8($global(7));
    long capacity = $load8($global(8));
    if (length == capacity) {
        long bigger = capacity * 2 + 64;
        long queue = $pages(bigger * 40);
        $copy(queue, $load8($global(6)), length * 40);
        if (capacity > 0) {
            long call = $number(73, 11, 215);
            $system(call, $load8($global(6)), capacity * 40, 0, 0, 0, 0);
        }
        $store8($global(6), queue);
        $store8($global(8), bigger);
    }
    long place = $load8($global(6)) + length * 40;
    $store8(place, p);
    $store8(place + 8, count);
    $store8(place + 16, size);
    $store8(place + 24, bytes);
    $store8(place + 32, drop);
    $store8($global(7), length + 1);
    if ($load8($global(9)) != 0) { return; }
    $store8($global(9), 1);
    while ($load8($global(7)) > 0) {
        long last = $load8($global(7)) - 1;
        $store8($global(7), last);
        long from = $load8($global(6)) + last * 40;
        long items = $load8(from);
        long all = $load8(from + 8);
        long each = $load8(from + 16);
        long whole = $load8(from + 24);
        long call = $load8(from + 32);
        for (long i = 0; i < all; i++) { $call(call, items + i * each, 0); }
        $free(items, whole);
    }
    $store8($global(9), 0);
}

// ---- Output ----

void $writeTo(int file, long start, long size) {
    mut long p = start;
    mut long left = size;
    long call = $number(4, 1, 64);
    while (left > 0) {
        long n = $system(call, file, p, left, 0, 0, 0);
        if (n == -4) { continue; }          // a signal came first
        if (n <= 0) {
            if (file == 1) {
                String message = "stopped [output]: The output could not be written.\n";
                $writeTo(2, $load8($address(ref message)), message.$length);
            }
            $exit(2);
        }
        p += n;
        left -= n;
    }
}

void $flush() {
    long n = $load8($global(4));
    $store8($global(4), 0);
    $writeTo(1, $load8($global(5)), n);
}

void $output(long p, long n) {
    long used = $load8($global(4));
    if (used + n > 65536) {
        $flush();
        if (n > 65536) {
            $writeTo(1, p, n);
            return;
        }
        $output(p, n);
        return;
    }
    $copy($load8($global(5)) + used, p, n);
    $store8($global(4), used + n);
}

void $exit(int code) {
    long call = $number(1, 231, 94);
    $system(call, code, 0, 0, 0, 0, 0);
}

void $print(ref String text) {
    $output($load8($address(ref text)), text.$length);
    String end = "\n";
    $output($load8($address(ref end)), 1);
}

void $writeBytes(ref List<byte> bytes) { $output($load8($address(ref bytes)), bytes.length); }

void $error(ref String text) { $writeTo(2, $load8($address(ref text)), text.$length); }

// ---- Stopping ----

String $hexDigit(int n) {
    String digits = "0123456789abcdef";
    return $text($load8($address(ref digits)) + n, 1);
}

String $quoted(ref String text) {
    mut String out = "\"";
    long p = $load8($address(ref text));
    int n = text.$length;
    for (int i = 0; i < n; i++) {
        int c = $load1(p + i);
        if (c == 34 || c == 92) { out += "\\"; }
        if (c < 32 || c == 127) {
            out += "\\u00";
            out += $hexDigit(c / 16);
            out += $hexDigit(c % 16);
        } else {
            $appendBytes($address(ref out), p + i, 1);
        }
    }
    out += "\"";
    return out;
}

// `quoted` is the address of a text from the program, or 0. It is kept apart from the runtime's message.
// The compiler calls this first if the program has more than one file. The names are separated by new lines.
void $setFiles(ref String names) { $store8($global(14), $address(ref names)); }

// The name of the file in which something happened, or an empty text for the program itself.
String $fileName(int number) {
    if (number == 0 || $load8($global(14)) == 0) { return ""; }
    long names = $load8($global(14));
    String all = $text($load8(names), $load4(names + 8));
    return $split(ref all, "\n", 0)[number] + ".mt";
}

// `place` is a line, plus 2,000,000 times the number of the file.
void $stopWith(int place, ref String code, ref String message, long quoted) {
    int line = place % 2_000_000;
    $flush();
    $store8($global(3), 9223372036854775807);           // the message needs a little memory
    mut String said = "";
    if (quoted != 0) {
        String text = $text($load8(quoted), $load4(quoted + 8));
        said = $quoted(ref text);
    }
    String file = $fileName(place / 2_000_000);
    mut String out = "stopped";
    if ($load8($global(1)) != 0) {
        out = "{\"stopped\": true, \"line\": " + $fromLong(line);
        if (file != "") { out += ", \"file\": \"" + file + "\""; }
        out += ", \"code\": \"" + code + "\", \"message\": \""
            + message + "\"";
        if (quoted != 0) { out += ", \"quoted\": " + said; }
        out += "}\n";
    } else {
        if (line > 0) { out += " at line " + $fromLong(line); }
        if (file != "") { out += " of " + file; }
        out += " [" + code + "]: " + message + "\n";
        if (quoted != 0) { out += "  program says: " + said + "\n"; }
    }
    $error(ref out);
    $exit(2);
}

void $stop(ref String message, int line) {
    $stopWith(line, "stop", "The program stopped itself.", $address(ref message));
}
void $overflow(int line) { $stopWith(line, "overflow", "The result does not fit in its number type.", 0); }
void $zeroDivide(int line) { $stopWith(line, "divide-by-zero", "A whole number was divided by zero.", 0); }
void $tooDeep(int line) { $stopWith(line, "too-deep", "Functions called each other too many times.", 0); }
// `line` is where the call is, and `rule` where the requirement is.
void $brokenCall(int line, int rule) {
    mut String message = "This call does not meet the requirement at line " + $fromLong(rule % 2_000_000);
    if (rule / 2_000_000 != line / 2_000_000) {
        String file = $fileName(rule / 2_000_000);
        if (file == "") { message += " of the program"; } else { message += " of " + file; }
    }
    $stopWith(line, "broken-requires", message + ".", 0);
}
void $brokenEnsures(int line) {
    $stopWith(line, "broken-ensures", "The function did not keep its promise.", 0);
}
void $badIndex(int line, long index, long length) {
    String message = "The position is " + $fromLong(index) + ", but the length is " + $fromLong(length) + ".";
    $stopWith(line, "bad-index", ref message, 0);
}

void $badShift(int line, long places, long bits) {
    String message = "A value with " + $fromLong(bits) + " bits cannot be shifted by " + $fromLong(places) + " places.";
    $stopWith(line, "bad-shift", ref message, 0);
}

void $timeUp() {            // runs at any moment, so it must not use memory or the output buffer
    if ($load8($global(1)) != 0) {
        $error("{\"stopped\": true, \"line\": 0, \"code\": \"out-of-time\", \"message\": \"The program ran longer than it may.\"}\n");
    } else {
        $error("stopped [out-of-time]: The program ran longer than it may.\n");
    }
    $exit(2);
}

// ---- Text ----

String $own(long p, long length, long capacity) {
    mut String s = "";
    long a = $address(ref s);
    $store8(a, p);
    $store4(a + 8, length);
    $store4(a + 12, capacity);
    return s;
}

String $text(long p, long n) {
    if (n <= 0) { return ""; }
    long mine = $allocate(n);
    $copy(mine, p, n);
    return $own(mine, n, n);
}

void $dropText(long s) {
    int capacity = $load4(s + 12);
    if (capacity > 0) { $free($load8(s), capacity); }
}

void $copyText(long to, long from) {
    int n = $load4(from + 8);
    $store8(to + 8, n);                     // the length, and capacity 0
    if ($load4(from + 12) == 0) {
        $store8(to, $load8(from));
        return;
    }
    if (n == 0) {
        $store8(to, 0);
        return;
    }
    long p = $allocate(n);
    $copy(p, $load8(from), n);
    $store8(to, p);
    $store4(to + 12, n);
}

void $appendBytes(long s, long start, long n) {
    if (n == 0) { return; }
    mut long p = start;
    long length = $load4(s + 8);
    long capacity = $load4(s + 12);
    long needed = length + n;
    if (needed > capacity) {
        long old = $load8(s);
        mut long offset = -1;
        if (p >= old && p < old + length) { offset = p - old; }     // `s += s`
        mut long most = capacity;
        if (length > most) { most = length; }
        long bigger = $grow(most, needed);
        mut long mine = 0;
        if (capacity > 0) {
            mine = $resize(old, capacity, bigger);
        } else {
            mine = $allocate(bigger);
            $copy(mine, old, length);
        }
        $store8(s, mine);
        $store4(s + 12, bigger);
        if (offset >= 0) { p = mine + offset; }
    }
    $copy($load8(s) + length, p, n);
    $store4(s + 8, needed);
}

void $append(long s, long more) { $appendBytes(s, $load8(more), $load4(more + 8)); }

String $concat(long a, long b) {
    long left = $load4(a + 8);
    long right = $load4(b + 8);
    if (left + right == 0) { return ""; }
    long capacity = $grow(0, left + right);
    long p = $allocate(capacity);
    $copy(p, $load8(a), left);
    $copy(p + left, $load8(b), right);
    return $own(p, left + right, capacity);
}

boolean $same(long p, long q, long n) {
    mut long i = 0;
    while (i + 8 <= n) {
        if ($load8(p + i) != $load8(q + i)) { return false; }
        i += 8;
    }
    while (i < n) {
        if ($load1(p + i) != $load1(q + i)) { return false; }
        i += 1;
    }
    return true;
}

boolean $equal(long a, long b) {
    long n = $load4(a + 8);
    return n == $load4(b + 8) && $same($load8(a), $load8(b), n);
}

int $compare(long a, long b) {              // the order of UTF-8 bytes is the order of the characters
    long p = $load8(a);
    long q = $load8(b);
    long left = $load4(a + 8);
    long right = $load4(b + 8);
    for (long i = 0; i < left && i < right; i++) {
        int x = $load1(p + i);
        int y = $load1(q + i);
        if (x != y) { return x - y; }
    }
    if (left < right) { return -1; }
    if (left > right) { return 1; }
    return 0;
}

// The size of the character that starts here, or 0 if it is not valid UTF-8.
int $charSize(long p, long left) {
    int a = $load1(p);
    if (a < 128) { return 1; }
    mut int n = 0;
    if (a >= 194 && a < 224) { n = 2; }
    if (a >= 224 && a < 240) { n = 3; }
    if (a >= 240 && a < 245) { n = 4; }
    if (n == 0 || n > left) { return 0; }
    for (int i = 1; i < n; i++) {
        int b = $load1(p + i);
        if (b < 128 || b >= 192) { return 0; }
    }
    int second = $load1(p + 1);
    if ((a == 224 && second < 160) || (a == 237 && second >= 160) || (a == 240 && second < 144)
        || (a == 244 && second >= 144)) {
        return 0;
    }
    return n;
}

boolean $isText(long p, long n) {
    mut long i = 0;
    while (i < n) {
        int size = $charSize(p + i, n - i);
        if (size == 0) { return false; }
        i += size;
    }
    return true;
}

boolean $isStart(long p) {
    int b = $load1(p);
    return b < 128 || b >= 192;
}

int $countIn(long p, long n) {
    mut int count = 0;
    for (long i = 0; i < n; i++) {
        if ($isStart(p + i)) { count += 1; }
    }
    return count;
}

int $countBytes(ref String s) { return s.$length; }
int $countChars(ref String s) { return $countIn($load8($address(ref s)), s.$length); }

String $slice(ref String s, int start, int end, int line) {
    long p = $load8($address(ref s));
    int n = s.$length;
    if (start < 0) { $badIndex(line, start, $countChars(ref s)); }
    if (end < start) { $badIndex(line, end, $countChars(ref s)); }
    mut int at = 0;
    mut int from = -1;
    mut int i = 0;
    while (true) {
        while (i < n && !$isStart(p + i)) { i += 1; }
        if (at == start && from < 0) { from = i; }
        if (at == end) { return $text(p + from, i - from); }
        if (i >= n) { $badIndex(line, end, at); }
        at += 1;
        i += 1;
    }
}

long $findBytes(ref String s, ref String part, long from) {
    long size = part.$length;
    if (size == 0) { return from; }
    long p = $load8($address(ref s));
    long q = $load8($address(ref part));
    int first = $load1(q);
    long last = s.$length - size;
    for (long i = from; i <= last; i++) {
        if ($load1(p + i) == first && $same(p + i, q, size)) { return i; }
    }
    return -1;
}

Option<int> $find(ref String s, ref String part) {
    long at = $findBytes(ref s, ref part, 0);
    if (at < 0) { return None; }
    return Some($countIn($load8($address(ref s)), at));
}

boolean $isSpace(int c) { return c == 32 || c == 9 || c == 13 || c == 10; }

String $trim(ref String s) {
    long p = $load8($address(ref s));
    mut long a = 0;
    mut long b = s.$length;
    while (a < b && $isSpace($load1(p + a))) { a += 1; }
    while (b > a && $isSpace($load1(p + b - 1))) { b -= 1; }
    return $text(p + a, b - a);
}

List<String> $split(ref String s, ref String separator, int line) {
    if (separator.$length == 0) {
        $stopWith(line, "empty-separator", "A text cannot be split at an empty text.", 0);
    }
    long p = $load8($address(ref s));
    mut List<String> parts = [];
    mut long from = 0;
    while (true) {
        long at = $findBytes(ref s, ref separator, from);
        if (at < 0) {
            add(mut ref parts, $text(p + from, s.$length - from));
            return parts;
        }
        add(mut ref parts, $text(p + from, at - from));
        from = at + separator.$length;
    }
}

String $join(ref List<String> parts, ref String separator) {
    mut String s = "";
    for (int i = 0; i < parts.length; i++) {
        if (i > 0) { s += separator; }
        s += parts[i];
    }
    return s;
}

List<String> $chars(ref String s) {
    long p = $load8($address(ref s));
    long n = s.$length;
    mut List<String> list = [];
    long to = $address(ref list);
    $sizeList(to, $countIn(p, n), 16);
    mut long out = $load8(to);
    mut long i = 0;
    while (i < n) {
        int size = $charSize(p + i, n - i);
        if (size == 1) {                    // most characters are ASCII, so those share one table
            $store8(out, $global(128) + $load1(p + i));
            $store8(out + 8, 1);
        } else {
            long mine = $allocate(size);
            $copy(mine, p + i, size);
            $store8(out, mine);
            $store4(out + 8, size);
            $store4(out + 12, size);
        }
        out += 16;
        i += size;
    }
    return list;
}

List<byte> $toBytes(ref String s) {
    mut List<byte> list = [];
    long to = $address(ref list);
    $sizeList(to, s.$length, 1);
    $copy($load8(to), $load8($address(ref s)), s.$length);
    return list;
}

Result<String> $fromBytes(ref List<byte> bytes) {
    long p = $load8($address(ref bytes));
    if (!$isText(p, bytes.length)) { return Fail("the bytes are not valid UTF-8"); }
    return Ok($text(p, bytes.length));
}

// ---- Lists ----

void $sizeList(long to, long n, long size) {
    if (n == 0) {
        $store8(to, 0);
        $store8(to + 8, 0);
        return;
    }
    $store8(to, $allocate(n * size));
    $store4(to + 8, n);
    $store4(to + 12, n);
}

long $addPlace(long list, long size) {      // makes room for one more item, and returns where it goes
    long length = $load4(list + 8);
    long capacity = $load4(list + 12);
    if (length == capacity) {
        long bigger = $grow(capacity, length + 1);
        $store8(list, $resize($load8(list), capacity * size, bigger * size));
        $store4(list + 12, bigger);
    }
    $store4(list + 8, length + 1);
    return $load8(list) + length * size;
}

long $insertPlace(long list, int i, long size, int line) {
    int length = $load4(list + 8);
    if (i < 0 || i > length) { $badIndex(line, i, length); }
    $addPlace(list, size);
    long at = $load8(list) + i * size;
    // The last byte moves first, because the two places overlap.
    mut long k = (length - i) * size;
    while (k >= 8) {
        k -= 8;
        $store8(at + k + size, $load8(at + k));
    }
    while (k > 0) {
        k -= 1;
        $store1(at + k + size, $load1(at + k));
    }
    return at;
}

void $takeOut(long list, int i, long size, long out, int line) {
    int length = $load4(list + 8);
    if (i < 0 || i >= length) { $badIndex(line, i, length); }
    long at = $load8(list) + i * size;
    $copy(out, at, size);
    $copy(at, at + size, (length - 1 - i) * size);
    $store4(list + 8, length - 1);
}

void $swap(long list, int i, int j, long size, int line) {
    int length = $load4(list + 8);
    if (i < 0 || i >= length) { $badIndex(line, i, length); }
    if (j < 0 || j >= length) { $badIndex(line, j, length); }
    long a = $load8(list) + i * size;
    long b = $load8(list) + j * size;
    mut long k = 0;
    while (k + 8 <= size) {
        long x = $load8(a + k);
        $store8(a + k, $load8(b + k));
        $store8(b + k, x);
        k += 8;
    }
    while (k < size) {
        int x = $load1(a + k);
        $store1(a + k, $load1(b + k));
        $store1(b + k, x);
        k += 1;
    }
}

void $copyList(long to, long from, long size, long copy) {
    int n = $load4(from + 8);
    $sizeList(to, n, size);
    long a = $load8(to);
    long b = $load8(from);
    if (copy == 0) {
        $copy(a, b, n * size);
        return;
    }
    for (long i = 0; i < n; i++) { $call(copy, a + i * size, b + i * size); }
}

void $dropList(long list, long size, long drop) {
    $dropBlock($load8(list), $load4(list + 8), size, $load4(list + 12) * size, drop);
}

// `kind` is the number of the type in the compiler: 1 int, 2 long, 3 double, 4 byte, 7 String.
// -0.0 comes before 0.0, and NaN comes last, so that every computer gives the same order.
boolean $isBefore(int kind, long a, long b) {
    if (kind == 1) { return $load4(a) < $load4(b); }
    if (kind == 2) { return $load8(a) < $load8(b); }
    if (kind == 4) { return $load1(a) < $load1(b); }
    if (kind == 7) { return $compare(a, b) < 0; }
    double x = $real($load8(a));
    double y = $real($load8(b));
    if (x != x) { return false; }
    if (y != y || x < y) { return true; }
    return x == y && $load8(a) < 0 && $load8(b) >= 0;
}

void $sortList(long list, long size, int kind) {
    long n = $load4(list + 8);
    if (n < 2) { return; }
    long all = n * size;
    long spare = $allocate(all);
    mut long from = $load8(list);
    mut long to = spare;
    mut long run = size;                    // runs of this many bytes are in order
    while (run < all) {
        for (long start = 0; start < all; start += run * 2) {
            mut long a = from + start;
            mut long a_end = a + run;
            if (a_end > from + all) { a_end = from + all; }
            mut long b = a_end;
            mut long b_end = b + run;
            if (b_end > from + all) { b_end = from + all; }
            mut long out = to + start;
            while (a < a_end || b < b_end) {
                if (b >= b_end || (a < a_end && !$isBefore(kind, b, a))) {
                    $copyItem(out, a, size);
                    a += size;
                } else {
                    $copyItem(out, b, size);
                    b += size;
                }
                out += size;
            }
        }
        long old = from;
        from = to;
        to = old;
        run *= 2;
    }
    if (from == spare) { $copy(to, from, all); }
    $free(spare, all);
}

void $copyItem(long to, long from, long size) {
    if (size == 4) {
        $store4(to, $load4(from));
    } else if (size == 1) {
        $store1(to, $load1(from));
    } else {
        $store8(to, $load8(from));
        if (size == 16) { $store8(to + 8, $load8(from + 8)); }
    }
}

// ---- Maps ----
// `key` is the address of 16 bytes: a String, or a number in the first 8. `text` says which.

long $hash(long key, boolean text) {
    mut long h = -3750763034362895579;
    if (text) {
        long p = $load8(key);
        long n = $load4(key + 8);
        for (long i = 0; i < n; i++) { h = $mul($xor(h, $load1(p + i)), 1099511628211); }
    } else {
        h = $mul($load8(key), -7046029254386353131);
    }
    return $xor(h, $shift(h, 32));
}

long $mapAt(long map, long key, boolean text, long hash) {
    if ($load4(map + 32) == 0) { return -1; }
    long entries = $load8(map);
    long table = $load8(map + 16);
    long mask = $load4(map + 36) - 1;
    mut long i = $and(hash, mask);
    while (true) {
        long at = $load4(table + i * 4);
        if (at < 0) { return -1; }
        long entry = entries + at * 32;
        if ($load8(entry + 16) == hash && $load8(entry + 24) != 0) {
            if (text) {
                if ($equal(entry, key)) { return at; }
            } else if ($load8(entry) == $load8(key)) {
                return at;
            }
        }
        i = $and(i + 1, mask);
    }
}

long $mapFind(long map, long key, boolean text, long size) {
    if ($load4(map + 32) == 0) { return 0; }
    long at = $mapAt(map, key, text, $hash(key, text));
    if (at < 0) { return 0; }
    return $load8(map + 8) + at * size;
}

void $mapIndex(long map, long at) {
    long table = $load8(map + 16);
    long mask = $load4(map + 36) - 1;
    mut long i = $and($load8($load8(map) + at * 32 + 16), mask);
    while ($load4(table + i * 4) >= 0) { i = $and(i + 1, mask); }
    $store4(table + i * 4, at);
}

void $freeMap(long map, long size) {
    long capacity = $load4(map + 28);
    $free($load8(map), capacity * 32);
    $free($load8(map + 8), capacity * size);
    $free($load8(map + 16), $load4(map + 36) * 4);
}

void $sizeMap(long map, long needed, long size) {
    mut long capacity = 8;
    while (capacity < needed) { capacity *= 2; }
    if (capacity > 536870911) { $stopWith(0, "too-large", "A map grew too large.", 0); }
    $store8(map, $allocate(capacity * 32));
    $store8(map + 8, $allocate(capacity * size));
    long table = $allocate(capacity * 8);
    $store8(map + 16, table);
    $fill(table, 255, capacity * 8);
    $store4(map + 24, 0);
    $store4(map + 28, capacity);
    $store4(map + 32, 0);
    $store4(map + 36, capacity * 2);
}

// Adds an entry after the last one. There must be room.
void $mapAdd(long map, long key, long hash, long value, long size) {
    long at = $load4(map + 24);
    long entry = $load8(map) + at * 32;
    $copyItem(entry, key, 16);
    $store8(entry + 16, hash);
    $store8(entry + 24, 1);
    $copy($load8(map + 8) + at * size, value, size);
    $mapIndex(map, at);
    $store4(map + 24, at + 1);
    $store4(map + 32, $load4(map + 32) + 1);
}

void $put(long map, long key, boolean text, long value, long size, long drop) {
    long hash = $hash(key, text);
    long at = $mapAt(map, key, text, hash);
    if (at >= 0) {
        long old = $load8(map + 8) + at * size;
        if (drop != 0) { $call(drop, old, 0); }
        if (text) { $dropText(key); }
        $copy(old, value, size);
        return;
    }
    if ($load4(map + 24) == $load4(map + 28)) {     // make room, and leave removed entries behind
        mut Map<int, int> room = Map {};            // only its 40 bytes are used
        long bigger = $address(ref room);
        $sizeMap(bigger, ($load4(map + 32) + 1) * 2, size);
        long used = $load4(map + 24);
        for (long i = 0; i < used; i++) {
            long entry = $load8(map) + i * 32;
            if ($load8(entry + 24) != 0) {
                $mapAdd(bigger, entry, $load8(entry + 16), $load8(map + 8) + i * size, size);
            }
        }
        if ($load4(map + 28) > 0) { $freeMap(map, size); }
        $copy(map, bigger, 40);
        $fill(bigger, 0, 40);
    }
    $mapAdd(map, key, hash, value, size);
}

boolean $remove(long map, long key, boolean text, long out, long size) {
    if ($load4(map + 32) == 0) { return false; }
    long at = $mapAt(map, key, text, $hash(key, text));
    if (at < 0) { return false; }
    long entry = $load8(map) + at * 32;
    if (text) { $dropText(entry); }
    $fill(entry, 0, 16);
    $store8(entry + 24, 0);
    long value = $load8(map + 8) + at * size;
    $copy(out, value, size);
    $fill(value, 0, size);
    $store4(map + 32, $load4(map + 32) - 1);
    return true;
}

void $copyMap(long to, long from, boolean text, long size, long copy) {
    $fill(to, 0, 40);
    if ($load4(from + 32) == 0) { return; }
    $sizeMap(to, $load4(from + 32), size);
    long used = $load4(from + 24);
    String none = "";
    long key = $address(ref none);
    for (long i = 0; i < used; i++) {
        long entry = $load8(from) + i * 32;
        if ($load8(entry + 24) == 0) { continue; }
        if (text) { $copyText(key, entry); } else { $copyItem(key, entry, 16); }
        long at = $load4(to + 24);
        long value = $load8(from + 8) + i * size;
        $mapAdd(to, key, $load8(entry + 16), value, size);
        if (copy != 0) { $call(copy, $load8(to + 8) + at * size, value); }
    }
    $fill(key, 0, 16);
}

void $dropMap(long map, boolean text, long size, long drop) {
    if ($load4(map + 28) == 0) { return; }
    long used = $load4(map + 24);
    if (text) {
        for (long i = 0; i < used; i++) { $dropText($load8(map) + i * 32); }
    }
    long capacity = $load4(map + 28);
    long values = $load8(map + 8);          // removed values were set to zero, so all can be dropped
    $free($load8(map), capacity * 32);
    $free($load8(map + 16), $load4(map + 36) * 4);
    $dropBlock(values, used, size, capacity * size, drop);
}

void $keys(long to, long map, boolean text, long size) {
    $sizeList(to, $load4(map + 32), size);
    mut long out = $load8(to);
    long used = $load4(map + 24);
    for (long i = 0; i < used; i++) {
        long entry = $load8(map) + i * 32;
        if ($load8(entry + 24) == 0) { continue; }
        if (text) { $copyText(out, entry); } else { $copyItem(out, entry, size); }
        out += size;
    }
}

// ---- Numbers and text ----

String $fromLong(long x) {
    if (x == 0) { return "0"; }
    long p = $allocate(20);
    mut long at = p + 20;
    mut long rest = x;
    if (rest > 0) { rest = -rest; }         // the negative numbers reach one further
    while (rest != 0) {
        at -= 1;
        $store1(at, 48 - rest % 10);
        rest /= 10;
    }
    if (x < 0) {
        at -= 1;
        $store1(at, 45);
    }
    long n = p + 20 - at;
    $copy(p, at, n);
    return $own(p, n, 20);
}

String $fromBoolean(boolean x) {
    if (x) { return "true"; }
    return "false";
}

void $printLong(long x) { $print($fromLong(x)); }
void $printBoolean(boolean x) { $print($fromBoolean(x)); }
void $printDouble(double x) { $print($fromDouble(x)); }

// Large whole numbers are lists of parts below 1,000,000,000, the lowest first.

void $times(mut ref List<int> big, long by) {
    mut long carry = 0;
    for (int i = 0; i < big.length; i++) {
        long x = big[i] * by + carry;
        big[i] = toInt(x % 1_000_000_000);
        carry = x / 1_000_000_000;
    }
    while (carry > 0) {
        add(mut ref big, toInt(carry % 1_000_000_000));
        carry /= 1_000_000_000;
    }
}

void $timesPower(mut ref List<int> big, int base, int power) {
    mut long by = 1;
    for (int i = 0; i < power; i++) {
        by *= base;
        if (by > 100_000_000) {
            $times(mut ref big, by);
            by = 1;
        }
    }
    $times(mut ref big, by);
}

int $compareBig(ref List<int> a, ref List<int> b) {
    if (a.length != b.length) { return a.length - b.length; }
    for (int i = a.length - 1; i >= 0; i--) {
        if (a[i] < b[i]) { return -1; }
        if (a[i] > b[i]) { return 1; }
    }
    return 0;
}

void $subtractBig(mut ref List<int> a, ref List<int> b) {       // a is not smaller
    mut int borrow = 0;
    for (int i = 0; i < a.length; i++) {
        mut int x = a[i] - borrow;
        if (i < b.length) { x -= b[i]; }
        borrow = 0;
        if (x < 0) {
            x += 1_000_000_000;
            borrow = 1;
        }
        a[i] = x;
    }
    while (a.length > 0 && a[a.length - 1] == 0) { removeLast(mut ref a); }
}

// The `double` nearest to these digits, followed by `zeros` more: 0.digits * 10^(length + zeros).
double $toNearest(ref List<int> digits, int zeros) {
    mut int first = 0;
    while (first < digits.length && digits[first] == 0) { first += 1; }
    mut int count = digits.length - first;
    if (count == 0 || count + zeros < -330) { return 0.0; }
    if (count + zeros > 310) { return $real(9218868437227405312); }
    if (count <= 15 && zeros >= -22 && zeros <= 22) {           // every step is exact, except the last
        mut double x = 0.0;
        for (int i = first; i < digits.length; i++) { x = x * 10.0 + digits[i]; }
        mut double power = 1.0;
        for (int i = 0; i < zeros || i < -zeros; i++) { power *= 10.0; }
        if (zeros < 0) { return x / power; }
        return x * power;
    }
    mut int exponent = zeros;
    mut int last = digits.length;
    if (count > 800) {                      // more digits only matter by not being zero
        last = first + 800;
        exponent += count - 800;
        count = 800;
    }
    mut List<int> a = [];
    for (int i = first; i < last; i++) {
        $times(mut ref a, 10);
        $addTo(mut ref a, digits[i]);
    }
    if (last < digits.length) {
        $times(mut ref a, 10);
        $addTo(mut ref a, 1);
        exponent -= 1;
        count += 1;
    }
    mut List<int> b = [1];
    if (exponent > 0) { $timesPower(mut ref a, 10, exponent); } else { $timesPower(mut ref b, 10, -exponent); }
    // Find the power of two for which a / b is at least 1 and below 2.
    mut int two = (count + exponent) * 10 / 3 - 4;
    if (two > 0) { $timesPower(mut ref b, 2, two); } else { $timesPower(mut ref a, 2, -two); }
    while ($compareBig(ref a, ref b) < 0) {
        $times(mut ref a, 2);
        two -= 1;
    }
    while (true) {
        mut List<int> twice = copy(ref b);
        $times(mut ref twice, 2);
        if ($compareBig(ref a, ref twice) < 0) { break; }
        b = twice;
        two += 1;
    }
    mut int bits = 53;
    if (two < -1022) { bits = 53 - (-1022 - two); }             // the smallest numbers have fewer digits
    if (bits < 0) { return 0.0; }
    mut long result = 0;
    for (int i = 0; i < bits; i++) {
        result *= 2;
        if ($compareBig(ref a, ref b) >= 0) {
            $subtractBig(mut ref a, ref b);
            result += 1;
        }
        $times(mut ref a, 2);
    }
    int rest = $compareBig(ref a, ref b);
    if (rest > 0 || (rest == 0 && result % 2 == 1)) { result += 1; }
    if (two < -1022) { return $real(result); }
    long whole = result + (toLong(two) + 1022) * 4503599627370496;      // a carry moves into the exponent
    if (whole >= 9218868437227405312) { return $real(9218868437227405312); }
    return $real(whole);
}

void $addTo(mut ref List<int> big, int digit) {
    if (big.length == 0) {
        if (digit > 0) { add(mut ref big, digit); }
    } else {
        big[0] += digit;                    // the lowest digit is 0, because it was just multiplied by 10
    }
}

// The shortest digits that read back as the same number, written without an exponent.
String $fromDouble(double value) {
    if (value != value) { return "NaN"; }
    long all = $bits(value);
    mut String s = "";
    mut long bits = all;
    if (all < 0) {
        s = "-";
        bits = all + 9223372036854775807 + 1;
    }
    double x = $real(bits);
    if (bits == 9218868437227405312) { return s + "Infinity"; }
    if (x < 9007199254740992.0 && toDouble(toLong(x)) == x) { return s + $fromLong(toLong(x)) + ".0"; }

    // All digits of the exact value: a number m * 2^e with a negative e is m * 5^-e / 10^-e.
    long exponent = bits / 4503599627370496;
    mut long m = bits % 4503599627370496;
    mut int e = -1074;
    if (exponent > 0) {
        m += 4503599627370496;
        e = toInt(exponent) - 1075;
    }
    mut List<int> big = [1];
    $times(mut ref big, m / 100_000_000);
    $times(mut ref big, 100_000_000);
    $addLarge(mut ref big, m % 100_000_000);
    if (e > 0) { $timesPower(mut ref big, 2, e); } else { $timesPower(mut ref big, 5, -e); }
    mut List<int> exact = [];
    for (int i = big.length - 1; i >= 0; i--) {
        mut int by = 100_000_000;
        while (by > 0) {
            int digit = big[i] / by % 10;
            if (exact.length > 0 || digit > 0) { add(mut ref exact, digit); }
            by /= 10;
        }
    }
    mut int point = exact.length;           // how many digits come before the decimal point
    if (e < 0) { point += e; }

    // Any number with up to 15 digits survives becoming a `double`, except among the smallest ones.
    mut int size = 15;
    if (exponent == 0) { size = 1; }
    mut List<int> digits = [];
    mut int shift = 0;
    mut boolean up = false;
    while (true) {
        digits = $rounded(ref exact, size, up);
        shift = 0;
        if (digits.length > size) {         // 9.99 became 10.0
            removeLast(mut ref digits);
            shift = 1;
        }
        if (size == 17 || $toNearest(ref digits, point + shift - size) == x) { break; }
        // Above a power of two the numbers lie further apart, so there the next text up may be good too.
        if (bits % 4503599627370496 == 0 && !up) {
            up = true;
        } else {
            up = false;
            size += 1;
        }
    }
    point += shift;
    while (digits.length > 1 && digits[digits.length - 1] == 0) { removeLast(mut ref digits); }
    if (point <= 0) { s += "0"; }
    for (int i = 0; i < point; i++) {
        if (i < digits.length) { s += $fromLong(digits[i]); } else { s += "0"; }
    }
    s += ".";
    for (int i = point; i < 0; i++) { s += "0"; }
    if (point >= digits.length) { s += "0"; }
    mut int from = point;
    if (from < 0) { from = 0; }
    for (int i = from; i < digits.length; i++) { s += $fromLong(digits[i]); }
    return s;
}

void $addLarge(mut ref List<int> big, long more) {
    mut long carry = more;
    mut int i = 0;
    while (carry > 0) {
        if (i == big.length) { add(mut ref big, 0); }
        long x = big[i] + carry;
        big[i] = toInt(x % 1_000_000_000);
        carry = x / 1_000_000_000;
        i += 1;
    }
}

// The first `size` digits, rounded, or always up. It returns one more if every digit was a 9.
List<int> $rounded(ref List<int> exact, int size, boolean always) {
    mut List<int> digits = [];
    for (int i = 0; i < size; i++) {
        if (i < exact.length) { add(mut ref digits, exact[i]); } else { add(mut ref digits, 0); }
    }
    if (exact.length <= size) { return digits; }
    mut boolean up = always || exact[size] > 5;
    if (exact[size] == 5 && !always) {
        up = digits[size - 1] % 2 == 1;
        for (int i = size + 1; i < exact.length; i++) { up = up || exact[i] > 0; }
    }
    if (!up) { return digits; }
    for (int i = size - 1; i >= 0; i--) {
        if (digits[i] < 9) {
            digits[i] += 1;
            return digits;
        }
        digits[i] = 0;
    }
    insert(mut ref digits, 0, 1);
    return digits;
}

Result<long> $parseWhole(ref String s, long least, long most) {
    long p = $load8($address(ref s));
    int n = s.$length;
    boolean negative = n > 0 && $load1(p) == 45;
    mut int i = 0;
    if (negative) { i = 1; }
    if (i == n) { return Fail("not a whole number"); }
    mut long value = 0;                     // negative, because that range is larger
    mut boolean fits = true;
    while (i < n) {
        int digit = $load1(p + i) - 48;
        if (digit < 0 || digit > 9) { return Fail("not a whole number"); }
        if (value < -922337203685477580 || (value == -922337203685477580 && digit > 8)) { fits = false; }
        if (fits) { value = value * 10 - digit; }
        i += 1;
    }
    if (!negative) {
        if (value < -9223372036854775807) { fits = false; } else { value = -value; }
    }
    if (!fits || value < least || value > most) { return Fail("the number is out of range"); }
    return Ok(value);
}

Result<int> $parseInt(ref String s) { return Ok(toInt($parseWhole(ref s, -2147483648, 2147483647)?)); }
Result<long> $parseLong(ref String s) {
    return $parseWhole(ref s, -9223372036854775808, 9223372036854775807);
}

Result<double> $parseDouble(ref String s) {
    long p = $load8($address(ref s));
    int n = s.$length;
    mut List<int> digits = [];
    mut int i = 0;
    if (n > 0 && $load1(p) == 45) { i = 1; }
    int start = i;
    mut int point = -1;
    while (i < n) {
        int c = $load1(p + i);
        if (c == 46 && point < 0 && i > start) {
            point = i;
        } else if (c >= 48 && c <= 57) {
            add(mut ref digits, c - 48);
        } else {
            return Fail("not a number");
        }
        i += 1;
    }
    if (digits.length == 0 || point == n - 1) { return Fail("not a number"); }
    mut int zeros = 0;
    if (point >= 0) { zeros = point + 1 - n; }
    double x = $toNearest(ref digits, zeros);
    if (start == 1) { return Ok(-x); }
    return Ok(x);
}

// ---- Input ----

Result<String> $readAll() {
    $flush();
    mut String s = "";
    long a = $address(ref s);
    long call = $number(3, 0, 63);
    mut long length = 0;
    mut long capacity = 0;
    while ($load8($global(13)) == 0) {
        if (capacity - length < 65536) {
            long bigger = $grow(capacity, length + 65536);
            $store8(a, $resize($load8(a), capacity, bigger));
            $store4(a + 12, bigger);
            capacity = bigger;
        }
        long n = $system(call, 0, $load8(a) + length, capacity - length, 0, 0, 0);
        if (n == 0) { $store8($global(13), 1); }
        if (n < 0 && n != -4) { return Fail("the input could not be read"); }
        if (n > 0) {
            length += n;
            $store4(a + 8, length);
        }
    }
    return Ok(s);
}

Result<String> $readInput() {
    String s = $readAll()?;
    if (!$isText($load8($address(ref s)), s.$length)) { return Fail("the input is not valid UTF-8"); }
    return Ok(s);
}

Result<List<byte>> $readBytes() {
    String s = $readAll()?;
    mut List<byte> bytes = [];              // it has the same form, so the block changes its owner
    long a = $address(ref s);
    $copy($address(ref bytes), a, 16);
    $fill(a, 0, 16);
    return Ok(bytes);
}

// ---- Network ----
// Only the library can call these. A program may listen only if whoever started it allowed that.

// Is `what` in the setting MOTE_ALLOW, which has words with commas between them?
boolean $allowed(ref String what) {
    long stack = $load8($global(15));
    String name = "MOTE_ALLOW=";
    long q = $load8($address(ref name));
    long n = name.$length;
    for (long at = stack + ($load8(stack) + 2) * 8; $load8(at) != 0; at += 8) {
        long p = $load8(at);
        mut long i = 0;
        while (i < n && $load1(p + i) == $load1(q + i)) { i += 1; }
        if (i < n) { continue; }
        mut long size = n;
        while ($load1(p + size) != 0) { size += 1; }
        String given = $text(p + n, size - n);
        for (ref String word : $split(ref given, ",", 0)) {
            if (word == what) { return true; }
        }
    }
    return false;
}

// Sets an option of a socket to one or two numbers.
void $option(int socket, long level, long name, long value, long size) {
    long p = $allocate(16);
    $store8(p, value);
    $store8(p + 8, 0);
    long call = $number(105, 54, 208);
    $system(call, socket, level, name, p, size, 0);
    $free(p, 16);
}

// Writing to someone who has left would otherwise end the program with a signal. The write fails all the same.
void $ignoreLeaving() {
    long p = $allocate(32);
    $fill(p, 0, 32);
    $store8(p, 1);
    $system($number(46, 13, 134), 13, p, 0, 8, 0, 0);
    $free(p, 32);
}

// From now on, a call for this socket returns at once, even if there is nothing to do.
void $neverWait(int socket) {
    mut long flags = 4;
    if ($linux()) { flags = 2048; }
    $system($number(92, 72, 25), socket, 4, flags, 0, 0, 0);
}

// macOS allows only 256 open files and sockets at first. Asks for 4,096, or as many as it may have.
void $moreFiles() {
    long p = $allocate(16);
    mut long which = 8;
    if ($linux()) { which = 7; }
    if ($system($number(194, 97, 163), which, p, 0, 0, 0, 0) == 0 && $load8(p) >= 0 && $load8(p) < 4096) {
        mut long most = $load8(p + 8);
        if (most < 0 || most > 4096) { most = 4096; }
        $store8(p, most);
        $system($number(195, 160, 164), which, p, 0, 0, 0, 0);
    }
    $free(p, 16);
}

Result<int> $netListen(int port) {
    String words = "listen:" + $fromLong(port);
    boolean everywhere = $allowed("listen-public:" + $fromLong(port));
    if (!everywhere && !$allowed(ref words)) {
        return Fail("the program may not listen on port " + $fromLong(port) + ". Whoever starts it can allow it: --allow " + words);
    }
    if (port < 1 || port > 65535) { return Fail("there is no port " + $fromLong(port)); }
    long socket = $system($number(97, 41, 198), 2, 1, 0, 0, 0, 0);
    if (socket < 0) { return Fail("the system gives no socket"); }
    $ignoreLeaving();
    // After a restart, the port can be used again at once.
    if ($linux()) { $option(toInt(socket), 1, 2, 1, 4); } else { $option(toInt(socket), 65535, 4, 1, 4); }
    long p = $allocate(16);
    $fill(p, 0, 16);
    if ($linux()) {
        $store1(p, 2);
    } else {
        $store1(p, 16);
        $store1(p + 1, 2);
    }
    $store1(p + 2, port / 256);
    $store1(p + 3, port % 256);
    if (!everywhere) {                      // 127.0.0.1: only programs on the same computer
        $store1(p + 4, 127);
        $store1(p + 7, 1);
    }
    mut long result = $system($number(104, 49, 200), socket, p, 16, 0, 0, 0);
    $free(p, 16);
    if (result == 0) { result = $system($number(106, 50, 201), socket, 128, 0, 0, 0, 0); }
    $neverWait(toInt(socket));
    $moreFiles();
    if (result != 0) {
        $netClose(toInt(socket));
        return Fail("port " + $fromLong(port) + " cannot be used. Another program may have it");
    }
    return Ok(toInt(socket));
}

// Has the system nothing to give now, but may have later?
boolean $later(long result) {
    if ($linux()) { return result == -11 || result == -4; }
    return result == -35 || result == -4;
}

// The next connection that waits, or none. -1 if the system cannot give one, such as when too many files are open.
Option<int> $netAccept(int listener) {
    mut long gone = -53;                    // the other side left before we came to it
    if ($linux()) { gone = -103; }
    long socket = $system($number(30, 43, 202), listener, 0, 0, 0, 0, 0);
    if ($later(socket) || socket == gone) { return None; }
    if (socket < 0) { return Some(-1); }
    $neverWait(toInt(socket));
    return Some(toInt(socket));
}

// Waits until something can be done, or for so many milliseconds, or without an end for -1. Each item of `wanted` is a
// socket times 2, plus 1 to write to it instead of reading. Returns the positions in `wanted` of those that are ready.
Result<List<int>> $netReady(ref List<int> wanted, int milliseconds) {
    long size = 8 * toLong(wanted.length);
    long p = $allocate(size + 16);
    for (int i = 0; i < wanted.length; i++) {
        $store8(p + 8 * i, toLong(wanted[i]) / 2 + 4294967296 * (1 + 3 * toLong(wanted[i] % 2)));
    }
    mut long wait = milliseconds;
    if ($arm() && milliseconds >= 0) {      // it takes the address of the time, in seconds and billionths
        $store8(p + size, wait / 1000);
        $store8(p + size + 8, wait % 1000 * 1000000);
        wait = p + size;
    } else if ($arm()) {
        wait = 0;
    }
    long n = $system($number(230, 7, 73), p, wanted.length, wait, 0, 0, 0);
    mut List<int> ready = [];
    for (int i = 0; i < wanted.length && n > 0; i++) {
        if ($load1(p + 8 * i + 6) != 0) { add(mut ref ready, i); }
    }
    $free(p, size + 16);
    if (n < 0 && !$later(n)) { return Fail("the system cannot wait for connections"); }
    return Ok(ready);
}

// Up to `most` bytes that have come, or none if there is nothing yet. An empty list means that nothing more will come.
Option<List<byte>> $netRead(int socket, int most) {
    long call = $number(29, 45, 207);
    long p = $allocate(most);
    long n = $system(call, socket, p, most, 0, 0, 0);
    mut List<byte> bytes = [];
    if (n <= 0) {
        $free(p, most);
        if ($later(n)) { return None; }
        return Some(bytes);
    }
    $store8($address(ref bytes), p);
    $store4($address(ref bytes) + 8, n);
    $store4($address(ref bytes) + 12, most);
    return Some(bytes);
}

// Sends what comes after the first `from` bytes, and returns how many could be sent now, or -1 if the other side has left.
int $netWrite(int socket, ref List<byte> bytes, int from) {
    long call = $number(133, 44, 206);
    if (from < 0 || from >= bytes.length) { return 0; }
    long n = $system(call, socket, $load8($address(ref bytes)) + from, bytes.length - from, 0, 0, 0);
    if ($later(n)) { return 0; }
    if (n <= 0) { return -1; }
    return toInt(n);
}

// Says that nothing more will be sent. The other side can still send.
void $netFinish(int socket) {
    long call = $number(134, 48, 210);
    $system(call, socket, 1, 0, 0, 0, 0);
}

// Milliseconds, to see how much time has passed. On macOS, they jump if somebody changes the clock.
long $netTime() {
    long p = $allocate(16);
    $fill(p, 0, 16);
    mut long part = 1000;
    if ($linux()) {
        $system($number(0, 228, 113), 1, p, 0, 0, 0, 0);
        part = 1000000;
    } else {
        $system(116, p, 0, 0, 0, 0, 0);
    }
    long time = $load8(p) * 1000 + $load4(p + 8) / part;
    $free(p, 16);
    return time;
}

void $netClose(int socket) {
    long call = $number(6, 3, 57);
    $system(call, socket, 0, 0, 0, 0, 0);
}

// ---- Starting and ending ----

// Finds `name=number` among the settings, which are texts that end with a zero byte.
long $setting(long settings, ref String name) {
    long q = $load8($address(ref name));
    long n = name.$length;
    mut long at = settings;
    while ($load8(at) != 0) {
        long p = $load8(at);
        mut long i = 0;
        while (i < n && $load1(p + i) == $load1(q + i)) { i += 1; }
        if (i == n && $load1(p + i) == 61) {
            mut long value = 0;
            i += 1;
            while ($load1(p + i) >= 48 && $load1(p + i) <= 57 && value < 1_000_000_000_000) {
                value = value * 10 + $load1(p + i) - 48;
                i += 1;
            }
            return value;
        }
        at += 8;
    }
    return 0;
}

// Gets the stack that the system made, which starts with the arguments and the settings. Returns a
// larger stack for the program.
long $begin(long stack) {
    $store8($global(15), stack);
    $store8($global(3), 9223372036854775807);
    $store8($global(5), $pages(65536));
    for (long i = 0; i < 128; i++) { $store1($global(128) + i, i); }
    long settings = stack + ($load8(stack) + 2) * 8;
    $store8($global(1), $setting(settings, "MOTE_JSON"));
    $store8($global(12), $setting(settings, "MOTE_CHECK_MEMORY"));
    long megabytes = $setting(settings, "MOTE_MEGABYTES");
    if (megabytes > 0 && megabytes < 1_000_000_000) { $store8($global(3), megabytes * 1048576); }
    long seconds = $setting(settings, "MOTE_SECONDS");
    if (seconds > 0) { $limitTime(seconds); }
    long size = 67108864;
    long end = $pages(size);
    $store8($global(0), end + 1048576);     // the rest is for the runtime itself
    return end + size;
}

void $limitTime(long seconds) {
    long p = $allocate(32);
    $fill(p, 0, 32);
    $store8(p, $handler());
    if ($linux()) {
        $store8(p + 8, 67108864);
        $store8(p + 16, $handler());
        $system($number(0, 13, 134), 14, p, 0, 8, 0, 0);
    } else {
        $store8(p + 8, $handler());         // macOS starts this one, which never returns
        $system(46, 14, p, 0, 0, 0, 0);
    }
    $fill(p, 0, 32);
    $store8(p + 16, seconds);
    long call = $number(83, 38, 103);
    $system(call, 0, p, 0, 0, 0, 0);
    $free(p, 32);
}

void $finish() {
    $flush();
    long used = $load8($global(2));
    if ($load8($global(12)) != 0 && used != 0) {
        $error("memory was not freed: " + $fromLong(used) + " bytes\n");
        $exit(3);
    }
    $exit(0);
}

void $failed(ref String message) {
    $flush();
    $store8($global(3), 9223372036854775807);
    if ($load8($global(1)) != 0) {
        $error("{\"failed\": true, \"quoted\": " + $quoted(ref message) + "}\n");
    } else {
        $error("failed: " + message + "\n");
    }
    $exit(1);
}
