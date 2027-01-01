// The helper of `mote run`. It reads a program from its input, which is what the compiler wrote, puts it into
// memory and starts it. Nothing is written to a file. The Makefile makes build/mote-start from this file and runtime.mt.
//
// It is a part of the runtime, because it needs raw memory, but no other program contains it. So neither programs nor the
// compiler can start anything.
//
// The new program takes the place of this one in the same process, and keeps its number, settings and limits. Its input
// comes from file 3, which `bin/mote` has kept for it. The last steps remove this code from memory, so they
// cannot be a part of it: they are a list, and a few instructions in a page of their own go through that list.
//
// It ends with code 3 if the input is a list of mistakes, which it shows, and with 4 if the input is empty or ends too early.

// Adds one step to the list: a call of the system, or -1 to copy memory, or -2 to start the program.
long $step(long list, long what, long a, long b, long c, long d) {
    $store8(list, what);
    if (what >= 0 && !$linux()) { $store8(list, what + 33554432); }
    $store8(list + 8, a);
    $store8(list + 16, b);
    $store8(list + 24, c);
    $store8(list + 32, d);
    $store8(list + 40, -1);                 // no file
    $store8(list + 48, 0);
    return list + 56;
}

// Was the file complete, or did the compiler end in the middle of it?
void $inFile(long end, long size) { if (end > size) { $exit(4); } }

// Steps that put one part of the program where it belongs. `access` is 1 to read, 2 to write and 4 to run.
long $part(long list, long from, long size, long address, long room, long access) {
    long inside = address % 4096;
    long start = address - inside;
    long pages = (inside + room + 4095) / 4096 * 4096;
    mut long next = list;
    if (pages == 0) { return next; }
    if ($linux()) {
        next = $step(next, 9, start, pages, 3, 50);         // new memory in this place
        next = $step(next, -1, address, from, size, 0);
        return $step(next, 10, start, pages, access, 0);    // from now on, only what the file allows
    }
    next = $step(next, 197, start, pages, 3, 4114);
    next = $step(next, -1, address, from, size, 0);
    return $step(next, 74, start, pages, access, 0);
}

void main() {
    $store8($global(3), 9223372036854775807);               // the limits are for the program, not for this
    long timer = $pages(4096);
    mut long read = 3;
    mut long free = 73;
    if ($linux()) {
        read = 0;
        free = 11;
        $system(38, 0, timer, 0, 0, 0, 0);
    } else {
        $system(83, 0, timer, 0, 0, 0, 0);
    }
    mut long room = 1048576;
    mut long p = $pages(room);
    mut long size = 0;
    while (true) {
        if (size == room) {
            long bigger = $pages(room * 2);
            $copy(bigger, p, size);
            $system(free, p, room, 0, 0, 0, 0);
            p = bigger;
            room *= 2;
        }
        long n = $system(read, 0, p + size, room - size, 0, 0, 0);
        if (n == -4) { continue; }          // a signal came first
        if (n <= 0) { break; }
        size += n;
    }
    if (size == 0) { $exit(4); }
    mut boolean good = size >= 4096 && $load1(p) == 207 && $load1(p + 1) == 250;
    if ($linux()) { good = size >= 288 && $load1(p) == 127 && $load1(p + 1) == 69; }
    if (!good) {
        $writeTo(2, p, size);
        $exit(3);
    }
    if ($linux()) {
        $system(33, 3, 0, 0, 0, 0, 0);
        $system(3, 3, 0, 0, 0, 0, 0);
    } else {
        $system(90, 3, 0, 0, 0, 0, 0);
        $system(6, 3, 0, 0, 0, 0, 0);
    }

    long page = $pages(4096);
    mut long next = page + 256;
    mut long entry = 0;
    if ($linux()) {
        entry = $load8(p + 24);
        for (int i = 0; i < $load1(p + 56); i++) {
            long h = p + 64 + 56 * toLong(i);
            if ($load4(h) != 1) { continue; }
            $inFile($load8(h + 8) + $load8(h + 32), size);
            int flags = $load4(h + 4);      // 1 to run, 2 to write and 4 to read, which is the other way round
            next = $part(next, p + $load8(h + 8), $load8(h + 32), $load8(h + 16), $load8(h + 40),
                         flags / 4 + flags / 2 % 2 * 2 + flags % 2 * 4);
        }
    } else {
        mut long h = p + 32;
        for (int i = 0; i < $load4(p + 16); i++) {
            if ($load4(h) == 5) { entry = $load8(h + 16 + 16 * 8); }
            if ($load4(h) == 25 && $load4(h + 60) != 0) {
                $inFile($load8(h + 40) + $load8(h + 48), size);
                next = $part(next, p + $load8(h + 40), $load8(h + 48), $load8(h + 24), $load8(h + 32), $load4(h + 60));
            }
            h += $load4(h + 4);
        }
    }
    next = $step(next, free, p, room, 0, 0);
    next = $step(next, free, $load8($global(0)) - 1048576, 67108864, 0, 0);     // the stack of this program
    next = $step(next, -2, $load8($global(15)), entry, 0, 0);
    //  0  mov rbx, [rsp+8]       the list
    //  5  mov rax, [rbx]         the next step
    //     mov rdi, [rbx+8]       mov rsi, [rbx+16]      mov rdx, [rbx+24]
    //     mov r10, [rbx+32]      mov r8, [rbx+40]       mov r9, [rbx+48]
    // 32  add rbx, 56
    // 36  test rax, rax          js 45
    // 41  syscall                jmp 5
    // 45  cmp rax, -1            jne 58
    // 51  mov rcx, rdx           rep movsb              jmp 5
    // 58  mov rsp, rdi           jmp rsi
    List<int> code = [
        72, 139, 92, 36, 8, 72, 139, 3, 72, 139, 123, 8, 72, 139, 115, 16, 72, 139, 83, 24, 76, 139, 83, 32, 76, 139, 67, 40,
        76, 139, 75, 48, 72, 131, 195, 56, 72, 133, 192, 120, 4, 15, 5, 235, 216, 72, 131, 248, 255, 117, 7, 72, 137, 209,
        243, 164, 235, 203, 72, 137, 252, 255, 230
    ];
    for (int i = 0; i < code.length; i++) { $store1(page + i, code[i]); }
    mut long protect = 74;
    if ($linux()) { protect = 10; }
    $system(protect, page, 4096, 5, 0, 0, 0);
    $call(page, page + 256, 0);
}
