// Native code, part 3: writes each operation as instructions for 64-bit ARM. x86.mt does the same for Intel.
//
// Every instruction has 4 bytes. The numbers here are those of the manual, as decimal numbers, and the comment after one names it:
// registers and small numbers are added to it at their places, such as `reg + from * 32 + other * 65536`.
//
// Registers: x0 to x15 are free within one operation, and x16 and x17 for the functions that write several
// instructions. x19 to x27 hold the cells of a function that are used most, and every function gives them back as they
// were. x28 always holds the address of the globals. x29 is the base of the frame and x30 the return address.
// Number 31 is the stack pointer in some instructions, and zero in others.
//
// In the frame, from the top: the arguments, the return address, the old x29, the cells, the saved registers, and
// room for the arguments of calls. The stack pointer does not move inside a function, so everything is found from it.

import native/emit;
import native/machine;

void word(mut ref machine.Code o, long instruction) { machine.addNumber(mut ref o.bytes, instruction, 4); }

// An instruction with three registers: the result, and two it works with.
void three(mut ref machine.Code o, long instruction, int reg, int first, int second) {
    word(mut ref o, instruction + reg + 32 * first + 65536 * second);
}

void move(mut ref machine.Code o, int to, int from) {
    if (to != from) { three(mut ref o, 2852127712, to, 0, from); }               // mov
}

// Puts a number into a register, 16 bits at a time.
void number(mut ref machine.Code o, int reg, long value) {
    mut List<long> parts = [];
    mut long rest = value;
    mut int ones = 0;
    mut int zeros = 0;
    for (int i = 0; i < 4; i++) {
        mut long low = rest % 65536;
        if (low < 0) { low += 65536; }
        add(mut ref parts, low);
        rest = (rest - low) / 65536;
        if (low == 0) { zeros += 1; }
        if (low == 65535) { ones += 1; }
    }
    mut long usual = 0;                                                    // what the parts are that need no instruction
    if (ones > zeros) { usual = 65535; }
    mut boolean first = true;
    for (int i = 0; i < 4; i++) {
        long part = parts[i];
        if (part == usual && (i < 3 || !first)) { continue; }
        long place = toLong(reg) + 2097152 * toLong(i);
        if (!first) { word(mut ref o, 4068474880 + place + 32 * part); }          // movk
        else if (usual == 0) { word(mut ref o, 3531603968 + place + 32 * part); } // movz
        else { word(mut ref o, 2457862144 + place + 32 * (65535 - part)); }       // movn
        first = false;
    }
}

// `to` = `from` + `by`. Both may be the stack pointer. Uses x17 for a large number.
void plus(mut ref machine.Code o, int to, int from, long by) {
    if (by == 0 && to != 31 && from != 31) {
        move(mut ref o, to, from);
        return;
    }
    mut long instruction = 2432696320;                                     // add
    mut long size = by;
    if (by < 0) {
        instruction = 3506438144;                                          // sub
        size = -by;
    }
    if (size < 4096) {
        word(mut ref o, instruction + toLong(to + 32 * from) + 1024 * size);
    } else if (size < 16777216) {
        word(mut ref o, instruction + 4194304 + toLong(to + 32 * from) + 1024 * (size / 4096));
        if (size % 4096 != 0) { word(mut ref o, instruction + toLong(to + 32 * to) + 1024 * (size % 4096)); }
    } else {
        number(mut ref o, 17, by);
        three(mut ref o, 2334154752, to, from, 17);                        // add, with the stack pointer
    }
}

// ---- Memory ----

// Reads or writes `width` bytes at `base` + `offset`, where base 31 is the stack pointer. `kind`: 0 write, 1 read, and
// 2 and 3 the same for a `double`. Numbers of 4 bytes are read with their sign. Uses x16 if `offset` is large.
void onMemory(mut ref machine.Code o, int kind, int reg, int base, int offset, long width) {
    int size = toInt(width);
    mut long instruction = 0;
    if (size == 8) { instruction = [4160749568, 4164943872, 4227858432, 4232052736][kind]; }      // stur, ldur
    if (size == 4) { instruction = [3087007744, 3095396352][kind]; }              // stur, ldursw
    if (size == 1) { instruction = [939524096, 943718400][kind]; }              // sturb, ldurb
    if (offset >= 0 && offset % size == 0 && offset / size < 4096) {
        word(mut ref o, instruction + 16777216 + toLong(reg + 32 * base + 1024 * (offset / size)));
    } else if (offset >= -256 && offset < 256) {
        word(mut ref o, instruction + toLong(reg + 32 * base + 4096 * ((offset + 512) % 512)));
    } else {
        plus(mut ref o, 16, base, offset);
        word(mut ref o, instruction + 16777216 + toLong(reg + 32 * 16));
    }
}

// Can one instruction read or write two registers here?
boolean fitsPair(int offset) { return offset % 8 == 0 && offset >= -512 && offset <= 504; }

void pair(mut ref machine.Code o, boolean read, int reg, int other, int base, int offset) {
    mut long instruction = 2835349504;                                     // stp
    if (read) { instruction = 2839543808; }                                       // ldp
    word(mut ref o, instruction + toLong(reg + 32 * base + 1024 * other + 32768 * ((offset / 8 + 128) % 128)));
}

// ---- Operands ----

int placeOf(ref emit.Native n, ref machine.Code o, int a) { return o.frame + n.cells[a].offset; }

void fetch(ref emit.Native n, mut ref machine.Code o, int reg, int a) {
    if (a < 0) {
        number(mut ref o, reg, machine.constantOf(ref n, a));
        return;
    }
    int holder = machine.registerOf(ref n, ref o, a);
    if (holder >= 0) {
        move(mut ref o, reg, holder);
    } else {
        onMemory(mut ref o, 1, reg, 31, placeOf(ref n, ref o, a), n.cells[a].width);
    }
}

// The register to work out `d` in, which `keep` then writes to memory if `d` has none of its own.
int target(ref emit.Native n, ref machine.Code o, int d) {
    int holder = machine.registerOf(ref n, ref o, d);
    if (holder < 0) { return 9; }
    return holder;
}

void keep(ref emit.Native n, mut ref machine.Code o, int d, int reg) {
    int holder = machine.registerOf(ref n, ref o, d);
    if (holder >= 0) {
        move(mut ref o, holder, reg);
    } else {
        onMemory(mut ref o, 0, reg, 31, placeOf(ref n, ref o, d), n.cells[d].width);
    }
}

// The register that already holds `a`, or `spare` after loading it there.
int inRegister(ref emit.Native n, mut ref machine.Code o, int a, int spare) {
    int holder = machine.registerOf(ref n, ref o, a);
    if (holder >= 0) { return holder; }
    fetch(ref n, mut ref o, spare, a);
    return spare;
}

// The same for an instruction in which register 31 is zero.
int orZero(ref emit.Native n, mut ref machine.Code o, int a, int spare) {
    if (a < 0 && machine.constantOf(ref n, a) == 0) { return 31; }
    return inRegister(ref n, mut ref o, a, spare);
}

// Can `a` be a part of an instruction that adds, subtracts or compares?
boolean isSmall(ref emit.Native n, int a) {
    return a < 0 && machine.constantOf(ref n, a) > -4096 && machine.constantOf(ref n, a) < 4096;
}

// The base register of a place. Loads an address into `spare` if it must.
int baseOf(ref emit.Native n, mut ref machine.Code o, ref emit.Spot s, int spare) {
    if (s.pointer) { return inRegister(ref n, mut ref o, s.cell, spare); }
    return 31;
}
int offsetOf(ref emit.Native n, ref machine.Code o, ref emit.Spot s) {
    if (s.pointer) { return s.offset; }
    return placeOf(ref n, ref o, s.cell) + s.offset;
}

// ---- Jumps. Conditions by number: 0 equal, 1 not equal, 2 not below, 3 below, 4 negative, 6 overflow, 8 above, 9 not
// above, 10 not less, 11 less, 12 greater, 13 not greater. A number and the next are opposites ----

void fixHere(mut ref machine.Code o, int label) {
    add(mut ref o.label_fixes, machine.Fix { at: o.bytes.length, target: label });
}

void jumpTo(mut ref machine.Code o, int label) {
    fixHere(mut ref o, label);
    word(mut ref o, 335544320);                                            // b
}

// A jump that depends on something reaches 1 MB. In a larger function, its opposite jumps over one that reaches all.
void jumpWhen(mut ref machine.Code o, long instruction, long opposite, int label) {
    if (o.far) {
        word(mut ref o, opposite + 64);
        jumpTo(mut ref o, label);
    } else {
        fixHere(mut ref o, label);
        word(mut ref o, instruction);
    }
}

void jumpIf(mut ref machine.Code o, int condition, int label) {
    mut int opposite = condition + 1;
    if (condition % 2 == 1) { opposite = condition - 1; }
    jumpWhen(mut ref o, 1409286144 + condition, 1409286144 + opposite, label);  // b.cond
}

void jumpIfZero(mut ref machine.Code o, int reg, boolean zero, int label) {
    if (zero) {
        jumpWhen(mut ref o, 3019898880 + reg, 3036676096 + reg, label);    // cbz
    } else {
        jumpWhen(mut ref o, 3036676096 + reg, 3019898880 + reg, label);    // cbnz
    }
}

// A jump to the next instruction is left out.
void putLabel(mut ref machine.Code o, int label) {
    int here = o.bytes.length;
    int last = o.label_fixes.length - 1;
    if (last >= 0 && o.label_fixes[last].at == here - 4 && o.label_fixes[last].target == label && o.bytes[here - 1] == 20
        && !o.far && o.last_label != here) {
        removeLast(mut ref o.label_fixes);
        for (int i = 0; i < 4; i++) { removeLast(mut ref o.bytes); }
    }
    machine.putLabel(mut ref o, label);
    o.last_label = o.bytes.length;
}

// The label of the code that stops the program in this way.
int stopLabel(mut ref machine.Code o, int kind, int line, int a, int b) {
    for (ref machine.Stub s : o.stubs) {
        if (s.kind == kind && s.line == line && kind != 2 && kind != 4) { return -1 - s.at; }
    }
    int number = o.stubs.length;
    add(mut ref o.stubs, machine.Stub { kind: kind, line: line, at: number, a: a, b: b });
    return -1 - number;
}

void stopIf(mut ref machine.Code o, int condition, int kind, int line, int a, int b) {
    int label = stopLabel(mut ref o, kind, line, a, b);
    jumpIf(mut ref o, condition, label);
}

void callTo(mut ref machine.Code o, int unit) {
    add(mut ref o.unit_fixes, machine.Fix { at: o.bytes.length, target: unit });
    word(mut ref o, 2483027968);                                           // bl
}

// Calls code that was already written.
void callBack(mut ref machine.Code o, int at) {
    word(mut ref o, 2550136832 - toLong(o.bytes.length - at) / 4);
}

// Is this the first of two instructions that make an address?
public boolean isAddress(ref List<byte> out, int at) { return out[at + 3] == 210; }

// Fills in the number of a jump, a call, or a pair of instructions that makes an address.
public void putTarget(mut ref List<byte> out, int at, long target) {
    int kind = toInt(out[at + 3]);
    if (isAddress(ref out, at)) {                      // movz and movk, for the lower and the upper half
        addTo(mut ref out, at, target % 65536 * 32);
        addTo(mut ref out, at + 4, target / 65536 * 32);
        return;
    }
    long distance = (target - at) / 4;
    if (kind == 20 || kind == 148) { addTo(mut ref out, at, (distance + 67108864) % 67108864); }
    else { addTo(mut ref out, at, (distance + 524288) % 524288 * 32); }
}

void addTo(mut ref List<byte> out, int at, long value) {
    mut long all = value;
    for (int i = 3; i >= 0; i--) {
        mut long byte_value = toLong(out[at + i]);
        for (int k = 0; k < i; k++) { byte_value *= 256; }
        all += byte_value;
    }
    machine.putNumber(mut ref out, at, all);
}

// ---- One operation at a time ----

// Adds, subtracts or compares: `instruction` is for two registers, and `small` the same for a number that is a part of
// it. `less` is `small` for the opposite operation, which negative numbers need.
void combine(ref emit.Native n, mut ref machine.Code o, long instruction, long small, long less, int reg, int a, int b) {
    if (isSmall(ref n, b)) {
        int first = inRegister(ref n, mut ref o, a, 9);
        long value = machine.constantOf(ref n, b);
        if (value < 0) {
            word(mut ref o, less + toLong(reg + 32 * first) - 1024 * value);
        } else {
            word(mut ref o, small + toLong(reg + 32 * first) + 1024 * value);
        }
        return;
    }
    int first = orZero(ref n, mut ref o, a, 9);
    int second = inRegister(ref n, mut ref o, b, 10);
    three(mut ref o, instruction, reg, first, second);
}

void compareCells(ref emit.Native n, mut ref machine.Code o, int a, int b) {
    combine(ref n, mut ref o, 3942645760, 4043309056, 2969567232, 31, a, b);  // cmp
}

int signedCondition(int how) { return [0, 1, 11, 13, 12, 10][how]; }

// 1 or 0.
void keepCondition(ref emit.Native n, mut ref machine.Code o, int d, int condition) {
    mut int opposite = condition + 1;
    if (condition % 2 == 1) { opposite = condition - 1; }
    int reg = target(ref n, ref o, d);
    word(mut ref o, 2594113504 + toLong(reg + 4096 * opposite));           // cset
    keep(ref n, mut ref o, d, reg);
}

// A result of 4 bytes is kept with its sign, as 8 bytes, unless only 4 are written.
void keepSigned(ref emit.Native n, mut ref machine.Code o, int d, int reg) {
    if (n.cells[d].width != 4 || machine.registerOf(ref n, ref o, d) >= 0) {
        word(mut ref o, 2470476800 + reg + 32 * reg);                      // sxtw
    }
    keep(ref n, mut ref o, d, reg);
}

void stopUnlessByte(mut ref machine.Code o, int reg, int line) {
    word(mut ref o, 4043570207 + 32 * reg);                                // cmp reg, 255
    stopIf(mut ref o, 8, 0, line, -1, -1);
}

// Is the number in `reg` the same when only 4 bytes of it are left?
void stopUnlessInt(mut ref machine.Code o, int reg, int line) {
    three(mut ref o, 3944792095, 0, reg, reg);                             // cmp reg, its lower half
    stopIf(mut ref o, 1, 0, line, -1, -1);
}

void addOrSubtract(ref emit.Native n, mut ref machine.Code o, ref emit.Ins i, boolean minus) {
    int reg = target(ref n, ref o, i.d);
    mut List<long> forms = [2868903936, 2969567232, 4043309056];           // adds
    if (minus) { forms = [3942645760, 4043309056, 2969567232]; }                  // subs
    if (i.x != 8) { for (int k = 0; k < 3; k++) { forms[k] -= 2147483648; } }     // the same for 4 bytes
    combine(ref n, mut ref o, forms[0], forms[1], forms[2], reg, i.a, i.b);
    if (i.x == 1) { stopUnlessByte(mut ref o, reg, i.line); } else { stopIf(mut ref o, 6, 0, i.line, -1, -1); }
    if (i.x == 4) { keepSigned(ref n, mut ref o, i.d, reg); } else { keep(ref n, mut ref o, i.d, reg); }
}

void multiply(ref emit.Native n, mut ref machine.Code o, ref emit.Ins i) {
    int reg = target(ref n, ref o, i.d);
    int first = inRegister(ref n, mut ref o, i.a, 9);
    int second = inRegister(ref n, mut ref o, i.b, 10);
    if (i.x == 8) {
        three(mut ref o, 2604694528, 11, first, second);                   // smulh: the upper half
        three(mut ref o, 2600500224, reg, first, second);                  // mul
        three(mut ref o, 3951098911, 0, 11, reg);                          // is it only the sign of the lower?
        stopIf(mut ref o, 1, 0, i.line, -1, -1);
    } else {
        three(mut ref o, 2602597376, reg, first, second);                  // smull: 8 bytes from two times 4
        if (i.x == 1) { stopUnlessByte(mut ref o, reg, i.line); } else { stopUnlessInt(mut ref o, reg, i.line); }
    }
    keep(ref n, mut ref o, i.d, reg);
}

void divide(ref emit.Native n, mut ref machine.Code o, ref emit.Ins i, boolean remainder) {
    mut long short = 2147483648;
    if (i.x == 8) { short = 0; }
    int reg = target(ref n, ref o, i.d);
    int first = inRegister(ref n, mut ref o, i.a, 9);
    int second = inRegister(ref n, mut ref o, i.b, 10);
    boolean known = i.b < 0 && machine.constantOf(ref n, i.b) != 0 && machine.constantOf(ref n, i.b) != -1;
    if (!known) {
        int label = stopLabel(mut ref o, 1, i.line, -1, -1);
        jumpIfZero(mut ref o, second, true, label);
        if (!remainder && i.x != 1) {       // the least number divided by -1 does not fit
            word(mut ref o, 2969568287 - short + 32 * second);             // cmn second, 1
            word(mut ref o, 4198565888 - short + 32 * first);              // ccmp first, 1, 0, eq
            stopIf(mut ref o, 6, 0, i.line, -1, -1);
        }
    }
    mut int result = reg;
    if (remainder) { result = 11; }
    three(mut ref o, 2596277248 - short, result, first, second);           // sdiv
    if (remainder) {                        // first - result * second
        three(mut ref o, 2600501248 - short + 1024 * first, reg, result, second); // msub
    }
    if (i.x == 8) { keep(ref n, mut ref o, i.d, reg); } else { keepSigned(ref n, mut ref o, i.d, reg); }
}

// Loads a `double` into register `x` of those for them.
void fetchReal(ref emit.Native n, mut ref machine.Code o, int x, int a) {
    if (a >= 0 && machine.registerOf(ref n, ref o, a) < 0) {
        onMemory(mut ref o, 3, x, 31, placeOf(ref n, ref o, a), 8);
    } else {
        int reg = orZero(ref n, mut ref o, a, 9);
        three(mut ref o, 2657550336, x, reg, 0);                           // fmov
    }
}

void keepReal(ref emit.Native n, mut ref machine.Code o, int d, int x) {
    int holder = machine.registerOf(ref n, ref o, d);
    if (holder >= 0) {
        three(mut ref o, 2657484800, holder, x, 0);                        // fmov
    } else {
        onMemory(mut ref o, 2, x, 31, placeOf(ref n, ref o, d), 8);
    }
}

// There is no instruction for this. d4 is d1 doubled until it is nearly as large as d0, and is then taken away at each
// size on the way back. Nothing is ever rounded, so the result is exact.
void realRemainder(ref emit.Native n, mut ref machine.Code o, ref emit.Ins i) {
    fetchReal(ref n, mut ref o, 0, i.a);
    fetchReal(ref n, mut ref o, 1, i.b);
    word(mut ref o, 509657090);                                            // fabs d2, d0
    word(mut ref o, 509657123);                                            // fabs d3, d1
    word(mut ref o, 509624420);                                            // fmov d4, d3
    int strange = machine.newLabel(mut ref o);
    int larger = machine.newLabel(mut ref o);
    int down = machine.newLabel(mut ref o);
    int smaller = machine.newLabel(mut ref o);
    int signed = machine.newLabel(mut ref o);
    int done = machine.newLabel(mut ref o);
    word(mut ref o, 509616232);                                            // fcmp d3, 0
    jumpIf(mut ref o, 13, strange);                                        // also if it is not a number
    word(mut ref o, 509753413);                                            // fsub d5, d2, d2: 0 unless it is endless
    word(mut ref o, 509616296);                                            // fcmp d5, 0
    jumpIf(mut ref o, 1, strange);
    putLabel(mut ref o, larger);
    word(mut ref o, 509880453);                                            // fadd d5, d4, d4
    word(mut ref o, 509747360);                                            // fcmp d5, d2
    jumpIf(mut ref o, 8, down);
    word(mut ref o, 509624484);                                            // fmov d4, d5
    jumpTo(mut ref o, larger);
    putLabel(mut ref o, down);
    word(mut ref o, 509878336);                                            // fcmp d2, d4
    jumpIf(mut ref o, 4, smaller);
    word(mut ref o, 509884482);                                            // fsub d2, d2, d4
    putLabel(mut ref o, smaller);
    word(mut ref o, 509812864);                                            // fcmp d4, d3
    jumpIf(mut ref o, 0, signed);
    word(mut ref o, 510398470);                                            // fmov d6, 0.5
    word(mut ref o, 510003332);                                            // fmul d4, d4, d6
    jumpTo(mut ref o, down);
    putLabel(mut ref o, strange);
    word(mut ref o, 509675522);                                            // fmul d2, d0, d1
    word(mut ref o, 509745218);                                            // fdiv d2, d2, d2: not a number
    jumpTo(mut ref o, done);
    putLabel(mut ref o, signed);                                           // the result has the sign of the first
    word(mut ref o, 2657484809);                                           // fmov x9, d0
    word(mut ref o, 3069706313);                                           // tbz x9, 63, to the next but one
    word(mut ref o, 509689922);                                            // fneg d2, d2
    putLabel(mut ref o, done);
    keepReal(ref n, mut ref o, i.d, 2);
}

void toWhole(ref emit.Native n, mut ref machine.Code o, ref emit.Ins i) {
    fetchReal(ref n, mut ref o, 0, i.a);
    number(mut ref o, 9, -4332462841530417152);                            // -2 ^ 63 as a `double`
    word(mut ref o, 2657550625);                                           // fmov d1, x9
    word(mut ref o, 509681664);                                            // fcmp d0, d1
    stopIf(mut ref o, 11, 0, i.line, -1, -1);                              // also if it is not a number
    word(mut ref o, 509689889);                                            // fneg d1, d1
    word(mut ref o, 509681664);                                            // fcmp d0, d1
    stopIf(mut ref o, 10, 0, i.line, -1, -1);
    word(mut ref o, 2658664457);                                           // fcvtzs x9, d0
    fits(ref n, mut ref o, ref i, 9);
}

// Stops unless the number in `reg` fits in the type of the result.
void fits(ref emit.Native n, mut ref machine.Code o, ref emit.Ins i, int reg) {
    if (i.x == 4) { stopUnlessInt(mut ref o, reg, i.line); }
    if (i.x == 1) { stopUnlessByte(mut ref o, reg, i.line); }
    keep(ref n, mut ref o, i.d, reg);
}

void copyMemory(ref emit.Native n, mut ref machine.Code o, ref emit.Ins i) {
    int from = baseOf(ref n, mut ref o, ref i.from, 12);
    int to = baseOf(ref n, mut ref o, ref i.to, 13);
    int from_offset = offsetOf(ref n, ref o, ref i.from);
    int to_offset = offsetOf(ref n, ref o, ref i.to);
    int size = toInt(i.x);
    if (size > 64) {
        plus(mut ref o, 0, to, to_offset);
        plus(mut ref o, 1, from, from_offset);
        number(mut ref o, 2, size);
        int at = o.copy_at;
        callBack(mut ref o, at);
        return;
    }
    mut int k = 0;
    while (k + 16 <= size) {
        if (fitsPair(from_offset + k)) {
            pair(mut ref o, true, 9, 10, from, from_offset + k);
        } else {
            onMemory(mut ref o, 1, 9, from, from_offset + k, 8);
            onMemory(mut ref o, 1, 10, from, from_offset + k + 8, 8);
        }
        if (fitsPair(to_offset + k)) {
            pair(mut ref o, false, 9, 10, to, to_offset + k);
        } else {
            onMemory(mut ref o, 0, 9, to, to_offset + k, 8);
            onMemory(mut ref o, 0, 10, to, to_offset + k + 8, 8);
        }
        k += 16;
    }
    for (int width : [8, 4, 1]) {
        while (k + width <= size) {
            onMemory(mut ref o, 1, 9, from, from_offset + k, width);
            onMemory(mut ref o, 0, 9, to, to_offset + k, width);
            k += width;
        }
    }
}

void zeroMemory(ref emit.Native n, mut ref machine.Code o, ref emit.Ins i) {
    int to = baseOf(ref n, mut ref o, ref i.to, 13);
    int offset = offsetOf(ref n, ref o, ref i.to);
    int size = toInt(i.x);
    if (size > 64) {
        plus(mut ref o, 0, to, offset);
        number(mut ref o, 1, 0);
        number(mut ref o, 2, size);
        int at = o.fill_at;
        callBack(mut ref o, at);
        return;
    }
    mut int k = 0;
    while (k + 16 <= size && fitsPair(offset + k)) {
        pair(mut ref o, false, 31, 31, to, offset + k);
        k += 16;
    }
    for (int width : [8, 4, 1]) {
        while (k + width <= size) {
            onMemory(mut ref o, 0, 31, to, offset + k, width);
            k += width;
        }
    }
}

void passArguments(ref emit.Native n, mut ref machine.Code o, ref List<int> args) {
    for (int k = 0; k < args.length; k++) {
        int reg = orZero(ref n, mut ref o, args[k], 9);
        onMemory(mut ref o, 0, reg, 31, 8 * k, 8);
    }
}

// `d` = `b` + `a` * `x`
void itemAddress(ref emit.Native n, mut ref machine.Code o, ref emit.Ins i) {
    int reg = target(ref n, ref o, i.d);
    int a = orZero(ref n, mut ref o, i.a, 9);
    int b = orZero(ref n, mut ref o, i.b, 10);
    for (int k = 0; k < 20; k++) {
        if (i.x == machine.slicePower(k)) {
            three(mut ref o, 2332033024 + 1024 * k, reg, b, a);            // add, with a shifted
            keep(ref n, mut ref o, i.d, reg);
            return;
        }
    }
    number(mut ref o, 11, i.x);
    three(mut ref o, 2600468480 + 1024 * b, reg, a, 11);                   // madd
    keep(ref n, mut ref o, i.d, reg);
}

// The address of a text, or of a unit as it will be in memory. `putTarget` fills it in.
void makeAddress(mut ref machine.Code o, int reg) {
    word(mut ref o, 3531603968 + reg);                                     // movz
    word(mut ref o, 4070572032 + reg);                                     // movk, for the upper half
}

void oneOperation(ref emit.Native n, mut ref machine.Code o, ref emit.Ins i) {
    switch (ref i.op) {
        case Set -> {
            int holder = machine.registerOf(ref n, ref o, i.d);
            if (holder >= 0) {
                fetch(ref n, mut ref o, holder, i.a);
            } else {
                int reg = orZero(ref n, mut ref o, i.a, 9);
                keep(ref n, mut ref o, i.d, reg);
            }
        }
        case Load -> {
            int base = baseOf(ref n, mut ref o, ref i.from, 12);
            int reg = target(ref n, ref o, i.d);
            onMemory(mut ref o, 1, reg, base, offsetOf(ref n, ref o, ref i.from), i.x);
            keep(ref n, mut ref o, i.d, reg);
        }
        case Store -> {
            int base = baseOf(ref n, mut ref o, ref i.to, 13);
            int reg = orZero(ref n, mut ref o, i.a, 9);
            onMemory(mut ref o, 0, reg, base, offsetOf(ref n, ref o, ref i.to), i.x);
        }
        case Copy -> { copyMemory(ref n, mut ref o, ref i); }
        case Zero -> { zeroMemory(ref n, mut ref o, ref i); }
        case Address -> {
            int base = baseOf(ref n, mut ref o, ref i.from, 12);
            int reg = target(ref n, ref o, i.d);
            plus(mut ref o, reg, base, offsetOf(ref n, ref o, ref i.from));
            keep(ref n, mut ref o, i.d, reg);
        }
        case Global -> {
            int reg = target(ref n, ref o, i.d);
            plus(mut ref o, reg, 28, 8 * i.x);
            keep(ref n, mut ref o, i.d, reg);
        }
        case Text -> {
            int reg = target(ref n, ref o, i.d);
            add(mut ref o.data_fixes, machine.Fix { at: o.bytes.length, target: toInt(i.x) });
            makeAddress(mut ref o, reg);
            keep(ref n, mut ref o, i.d, reg);
        }
        case UnitAddress -> {
            int reg = target(ref n, ref o, i.d);
            add(mut ref o.unit_fixes, machine.Fix { at: o.bytes.length, target: toInt(i.x) });
            makeAddress(mut ref o, reg);
            keep(ref n, mut ref o, i.d, reg);
        }
        case Item -> { itemAddress(ref n, mut ref o, ref i); }
        case Bounds -> {
            compareCells(ref n, mut ref o, i.a, i.b);
            mut int kind = 2;
            if (i.x > 0) {
                kind = 4;
                o.shift_unit = toInt(i.x);
            }
            stopIf(mut ref o, 2, kind, i.line, i.a, i.b);
        }
        case Add -> { addOrSubtract(ref n, mut ref o, ref i, false); }
        case Subtract -> { addOrSubtract(ref n, mut ref o, ref i, true); }
        case Multiply -> { multiply(ref n, mut ref o, ref i); }
        case Divide -> { divide(ref n, mut ref o, ref i, false); }
        case Remainder -> { divide(ref n, mut ref o, ref i, true); }
        case Wrap -> {
            int reg = target(ref n, ref o, i.d);
            int a = orZero(ref n, mut ref o, i.a, 9);
            mut int b = 0;
            if (i.x != 7) { b = orZero(ref n, mut ref o, i.b, 10); }
            // mul, eor, and, lsr, orr, lsl, asr, sxtw
            List<long> kinds = [2600500224, 3388997632, 2315255808, 2596283392,
                                2852126720, 2596282368, 2596284416, 2470476800];
            three(mut ref o, kinds[toInt(i.x)], reg, a, b);
            keep(ref n, mut ref o, i.d, reg);
        }
        case Real -> {
            fetchReal(ref n, mut ref o, 0, i.a);
            fetchReal(ref n, mut ref o, 1, i.b);
            List<long> kinds = [509618176, 509622272, 509609984, 509614080];  // fadd, fsub, fmul, fdiv
            three(mut ref o, kinds[toInt(i.x)], 0, 0, 1);
            keepReal(ref n, mut ref o, i.d, 0);
        }
        case RealRemainder -> { realRemainder(ref n, mut ref o, ref i); }
        case RealNegate -> {
            int reg = target(ref n, ref o, i.d);
            int a = orZero(ref n, mut ref o, i.a, 9);
            three(mut ref o, 3527475200, reg, a, 0);                       // eor, with the highest bit
            keep(ref n, mut ref o, i.d, reg);
        }
        case Compare -> {
            compareCells(ref n, mut ref o, i.a, i.b);
            keepCondition(ref n, mut ref o, i.d, signedCondition(toInt(i.x)));
        }
        case RealCompare -> {
            fetchReal(ref n, mut ref o, 0, i.a);
            fetchReal(ref n, mut ref o, 1, i.b);
            word(mut ref o, 509681664);                                    // fcmp d0, d1
            // All but `!=` are false if one is not a number.
            keepCondition(ref n, mut ref o, i.d, [0, 1, 4, 9, 12, 10][toInt(i.x)]);
        }
        case Not -> {
            int reg = target(ref n, ref o, i.d);
            int a = orZero(ref n, mut ref o, i.a, 9);
            three(mut ref o, 1375731712, reg, a, 0);                       // eor, with 1
            keep(ref n, mut ref o, i.d, reg);
        }
        case ToReal -> {
            int a = orZero(ref n, mut ref o, i.a, 9);
            three(mut ref o, 2657222656, 0, a, 0);                         // scvtf
            keepReal(ref n, mut ref o, i.d, 0);
        }
        case ToWhole -> { toWhole(ref n, mut ref o, ref i); }
        case Fit -> {
            int reg = inRegister(ref n, mut ref o, i.a, 9);
            fits(ref n, mut ref o, ref i, reg);
        }
        case Label -> { putLabel(mut ref o, toInt(i.x)); }
        case Jump -> { jumpTo(mut ref o, toInt(i.x)); }
        case JumpIf -> {
            int reg = orZero(ref n, mut ref o, i.a, 9);
            jumpIfZero(mut ref o, reg, false, toInt(i.x));
        }
        case JumpUnless -> {
            int reg = orZero(ref n, mut ref o, i.a, 9);
            jumpIfZero(mut ref o, reg, true, toInt(i.x));
        }
        case JumpCompare -> {
            compareCells(ref n, mut ref o, i.a, i.b);
            jumpIf(mut ref o, signedCondition(i.d), toInt(i.x));
        }
        case Call -> {
            passArguments(ref n, mut ref o, ref i.args);
            callTo(mut ref o, toInt(i.x));
            if (i.d >= 0) { keep(ref n, mut ref o, i.d, 0); }
        }
        case CallAddress -> {
            passArguments(ref n, mut ref o, ref i.args);
            int reg = inRegister(ref n, mut ref o, i.a, 9);
            three(mut ref o, 3594452992, 0, reg, 0);                       // blr
        }
        case System -> {                    // the number is in x8, and a mistake comes back as a negative number
            List<int> places = [8, 0, 1, 2, 3, 4, 5];
            for (int k = 0; k < i.args.length; k++) { fetch(ref n, mut ref o, places[k], i.args[k]); }
            word(mut ref o, 3556769793);                                   // svc
            keep(ref n, mut ref o, i.d, 0);
        }
        case CopyBytes -> {
            fetch(ref n, mut ref o, 0, i.d);
            fetch(ref n, mut ref o, 1, i.a);
            fetch(ref n, mut ref o, 2, i.b);
            int at = o.copy_at;
            callBack(mut ref o, at);
        }
        case Fill -> {
            fetch(ref n, mut ref o, 0, i.d);
            fetch(ref n, mut ref o, 1, i.a);
            fetch(ref n, mut ref o, 2, i.b);
            int at = o.fill_at;
            callBack(mut ref o, at);
        }
        case Return -> {
            if (i.a >= 0) { fetch(ref n, mut ref o, 0, i.a); }
            savedRegisters(mut ref o, true);
            word(mut ref o, 2432697279);                                   // mov sp, x29
            word(mut ref o, 2831252477);                                   // ldp x29, x30, and back to the caller
            word(mut ref o, 3596551104);                                   // ret
        }
    }
}

// ---- Whole functions ----

// Writes the saved registers to the frame, or reads them back.
void savedRegisters(mut ref machine.Code o, boolean read) {
    mut int kind = 0;
    if (read) { kind = 1; }
    mut int k = 0;
    while (k < o.saved.length) {
        int at = o.saved_at + 8 * k;
        int reg = o.saved[k];
        if (k + 1 < o.saved.length && fitsPair(at)) {
            int other = o.saved[k + 1];
            pair(mut ref o, read, reg, other, 31, at);
            k += 2;
        } else {
            onMemory(mut ref o, kind, reg, 31, at, 8);
            k += 1;
        }
    }
}

// The start of the program, and the code that copies and fills memory.
public void begin(mut ref machine.Code o, int begin_unit, int main_unit) {
    word(mut ref o, 2432697312);                                           // mov x0, sp
    word(mut ref o, 3506504703);                                           // sub sp, sp, 64
    number(mut ref o, 28, machine.globalBase(true));
    word(mut ref o, 4177527776);                                           // str x0, [sp]
    callTo(mut ref o, begin_unit);
    word(mut ref o, 3506503711);                                           // sub sp, x0, 64
    callTo(mut ref o, main_unit);
    o.copy_at = o.bytes.length;
    for (long instruction : [               // x2 bytes from x1 to x0, from the first to the last
        4043325506,     //  0  subs x2, x2, 16
        1409286307,     //  4  b.lo 24
        2831231017,     //  8  ldp x9, x10, [x1], 16
        2827036681,     // 12  stp x9, x10, [x0], 16
        4043325506,     // 16  subs x2, x2, 16
        1426063266,     // 20  b.hs 8
        2969583682,     // 24  adds x2, x2, 16
        1409286304,     // 28  b.eq 48
        943723561,     // 32  ldrb w9, [x1], 1
        939529225,     // 36  strb w9, [x0], 1
        4043310146,     // 40  subs x2, x2, 1
        1426063265,     // 44  b.ne 32
        3596551104      // 48  ret
    ]) { word(mut ref o, instruction); }
    o.fill_at = o.bytes.length;
    for (long instruction : [               // x2 bytes at x0 become x1
        2453675041,     //  0  and x1, x1, 255
        2986394601,     //  4  mov x9, the number with 1 in every byte
        2601090081,     //  8  mul x1, x1, x9
        4043325506,     // 12  subs x2, x2, 16
        1409286275,     // 16  b.lo 32
        2827027457,     // 20  stp x1, x1, [x0], 16
        4043325506,     // 24  subs x2, x2, 16
        1426063298,     // 28  b.hs 20
        2969583682,     // 32  adds x2, x2, 16
        1409286272,     // 36  b.eq 52
        939529217,     // 40  strb w1, [x0], 1
        4043310146,     // 44  subs x2, x2, 1
        1426063297,     // 48  b.ne 40
        3596551104      // 52  ret
    ]) { word(mut ref o, instruction); }
}

// Writes the function that `n` has now.
public void assemble(ref emit.Native n, mut ref machine.Code o, int unit, int too_deep, ref List<int> stop_units) {
    int start = o.bytes.length;
    int unit_fixes = o.unit_fixes.length;
    int data_fixes = o.data_fixes.length;
    o.registers = Map {};
    o.saved = [];
    machine.chooseRegisters(ref n, mut ref o, [19, 20, 21, 22, 23, 24, 25, 26, 27]);
    o.far = false;
    assembleOnce(ref n, mut ref o, unit, too_deep, ref stop_units);
    if (o.bytes.length - start > 1000000) {         // once more, with jumps that reach further
        while (o.bytes.length > start) { removeLast(mut ref o.bytes); }
        while (o.unit_fixes.length > unit_fixes) { removeLast(mut ref o.unit_fixes); }
        while (o.data_fixes.length > data_fixes) { removeLast(mut ref o.data_fixes); }
        o.far = true;
        assembleOnce(ref n, mut ref o, unit, too_deep, ref stop_units);
    }
}

void assembleOnce(ref emit.Native n, mut ref machine.Code o, int unit, int too_deep, ref List<int> stop_units) {
    o.labels = [];
    for (int i = 0; i <= n.labels; i++) { add(mut ref o.labels, -1); }
    o.label_fixes = [];
    o.stubs = [];
    o.last_label = -1;
    mut int most_args = 0;
    for (ref emit.Ins i : n.code) {
        if (i.args.length > most_args && i.op != emit.Op.System) { most_args = i.args.length; }
    }
    o.saved_at = 8 * most_args;
    o.frame = emit.roundUp(n.most + 8 * o.saved.length + 8 * most_args, 16);
    o.units[unit] = o.bytes.length;
    word(mut ref o, 2847898621);                                           // stp x29, x30, below the stack
    word(mut ref o, 2432697341);                                           // mov x29, sp
    int size = o.frame;
    if (!n.quiet) {
        plus(mut ref o, 9, 31, -size);
        word(mut ref o, 4181721994);                                       // ldr x10, [x28]
        word(mut ref o, 3943301439);                                       // cmp x9, x10
        stopIf(mut ref o, 3, 3, too_deep, -1, -1);
    }
    if (size > 0) { plus(mut ref o, 31, 31, -size); }
    savedRegisters(mut ref o, false);
    for (ref emit.Cell c : n.cells) {
        if (c.offset > 0 && has(ref o.registers, c.offset)) {
            onMemory(mut ref o, 1, orElse(get(ref o.registers, c.offset), 0), 31, size + c.offset, c.width);
        }
    }
    for (ref emit.Ins i : n.code) { oneOperation(ref n, mut ref o, ref i); }

    // The code that stops the program. It never comes back, so it may write over the frame.
    List<machine.Stub> stubs = copy(ref o.stubs);
    mut List<int> stub_at = [];
    mut List<int> calls = [-1, -1, -1, -1, -1];                                // the label of the call for each kind, which the later ones jump to
    for (ref machine.Stub s : stubs) {
        add(mut ref stub_at, o.bytes.length);
        boolean has_values = s.kind == 2 || s.kind == 4;
        if (has_values) {
            fetch(ref n, mut ref o, 1, s.a);
            fetch(ref n, mut ref o, 2, s.b);
        }
        number(mut ref o, 0, s.line);
        if (calls[s.kind] < 0) {
            calls[s.kind] = machine.newLabel(mut ref o);
            machine.putLabel(mut ref o, calls[s.kind]);
            word(mut ref o, 4177527776);                                   // str x0, [sp]
            if (has_values) { pair(mut ref o, false, 1, 2, 31, 8); }
            mut int stop_unit = o.shift_unit;
            if (s.kind < 4) { stop_unit = stop_units[s.kind]; }
            callTo(mut ref o, stop_unit);
        } else {
            jumpTo(mut ref o, calls[s.kind]);
        }
    }
    for (int k = 0; k < o.label_fixes.length; k++) {
        int label = o.label_fixes[k].target;
        mut int goal = 0;
        if (label < 0) { goal = stub_at[-1 - label]; } else { goal = o.labels[label]; }
        putTarget(mut ref o.bytes, o.label_fixes[k].at, goal);
    }
}
