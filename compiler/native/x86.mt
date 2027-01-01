// Native code, part 2: writes each operation as x86-64 instructions.

import native/emit;

// Registers by number: 0 rax, 1 rcx, 2 rdx, 3 rbx, 4 rsp, 5 rbp, 6 rsi, 7 rdi, 8 to 15 r8 to r15.
// rax, rcx, rdx, rsi and rdi are free within one operation. rbx and r12 to r15 hold the cells of a function
// that are used most, and every function gives them back as they were.
//
// In the frame, from the top: the arguments, the return address, the old rbp, the cells, the saved registers,
// and room for the arguments of calls.

public struct Fix { int at; int target; }          // 4 bytes that must become the distance to a label or a unit

// Code that stops the program. The kinds: 0 overflow, 1 division by zero, 2 bad index, 3 too many calls.
public struct Stub { int kind; int line; int at; int a; int b; }

public struct Code {
    boolean linux;
    List<byte> bytes;
    List<int> units;                        // where each unit starts, or -1
    List<Fix> unit_fixes;
    List<Fix> data_fixes;                   // the target is a place in the texts, or -1 - the number of a global
    List<int> labels;
    List<Fix> label_fixes;
    List<Stub> stubs;
    Map<int, int> registers;                // for the offset of a cell in the frame
    List<int> saved;
    int saved_at;
}

public long codeBase(boolean linux) {
    if (linux) { return 4194304; }
    return 4294967296;                      // macOS keeps the first 4 GB empty
}
public long dataBase(boolean linux) { return codeBase(linux) + 536870912; }
public long globalBase(boolean linux) { return codeBase(linux) + 805306368; }

public void addNumber(mut ref List<byte> out, long value, int size) {
    mut long rest = value;
    for (int i = 0; i < size; i++) {
        mut long low = rest % 256;
        if (low < 0) { low += 256; }
        add(mut ref out, toByte(low));
        rest = (rest - low) / 256;
    }
}

public void putNumber(mut ref List<byte> out, int at, long value) {
    mut List<byte> bytes = [];
    addNumber(mut ref bytes, value, 4);
    for (int i = 0; i < 4; i++) { out[at + i] = bytes[i]; }
}

public void one(mut ref Code o, int b) { add(mut ref o.bytes, toByte(b)); }

public void emitBytes(mut ref Code o, ref List<int> bytes) {
    for (int b : bytes) { one(mut ref o, b); }
}

// The start of an instruction. An `opcode` from 256 on has the byte 15 before it.
void start(mut ref Code o, int prefix, boolean wide, int opcode, int reg, int base) {
    if (prefix > 0) { one(mut ref o, prefix); }
    mut int rex = 64 + reg / 8 * 4 + base / 8;
    if (wide) { rex += 8; }
    // 64 alone says nothing, except that the registers 4 to 7 are meant where an instruction works on one byte.
    boolean small = opcode == 136 || opcode == 256 + 182 || (opcode >= 256 + 144 && opcode < 256 + 160);
    if (rex != 64 || (small && (reg >= 4 || base >= 4))) { one(mut ref o, rex); }
    if (opcode >= 256) { one(mut ref o, 15); }
    one(mut ref o, opcode % 256);
}

// An instruction on a register and memory at `base` + `offset`.
public void onMemory(mut ref Code o, int prefix, boolean wide, int opcode, int reg, int base, int offset) {
    start(mut ref o, prefix, wide, opcode, reg, base);
    mut int mode = 128;
    if (offset >= -128 && offset < 128) { mode = 64; }
    if (offset == 0 && base % 8 != 5) { mode = 0; }
    one(mut ref o, mode + reg % 8 * 8 + base % 8);
    if (base % 8 == 4) { one(mut ref o, 36); }
    if (mode == 64) { addNumber(mut ref o.bytes, offset, 1); }
    if (mode == 128) { addNumber(mut ref o.bytes, offset, 4); }
}

// An instruction on two registers. `reg` may also be part of the instruction.
public void onRegister(mut ref Code o, int prefix, boolean wide, int opcode, int reg, int other) {
    start(mut ref o, prefix, wide, opcode, reg, other);
    one(mut ref o, 192 + reg % 8 * 8 + other % 8);
}

// Puts a number into a register. This may change the flags.
public void number(mut ref Code o, int reg, long value) {
    if (value == 0) {
        onRegister(mut ref o, 0, false, 49, reg, reg);
    } else if (value >= 0 && value < 4294967296) {
        if (reg >= 8) { one(mut ref o, 65); }
        one(mut ref o, 184 + reg % 8);
        addNumber(mut ref o.bytes, value, 4);
    } else if (value < 0 && value >= -2147483648) {
        onRegister(mut ref o, 0, true, 199, 0, reg);
        addNumber(mut ref o.bytes, value, 4);
    } else {
        one(mut ref o, 72 + reg / 8);
        one(mut ref o, 184 + reg % 8);
        addNumber(mut ref o.bytes, value, 8);
    }
}

// Puts the address of a text or a global into a register. `target` is as in `data_fixes`.
public void addressOf(mut ref Code o, int reg, int target) {
    if (o.linux) {
        if (reg >= 8) { one(mut ref o, 65); }
        one(mut ref o, 184 + reg % 8);
    } else {                                // the addresses of macOS are too long for that, but the distance is not
        start(mut ref o, 0, true, 141, reg, 0);
        one(mut ref o, reg % 8 * 8 + 5);
    }
    add(mut ref o.data_fixes, Fix { at: o.bytes.length, target: target });
    addNumber(mut ref o.bytes, 0, 4);
}

// An instruction on a register and a number: `opcode` for a number of 4 bytes, and `opcode` + 2 for one of 1 byte.
public void withNumber(mut ref Code o, boolean wide, int opcode, int reg, int other, long value) {
    if (value >= -128 && value < 128) {
        onRegister(mut ref o, 0, wide, opcode + 2, reg, other);
        addNumber(mut ref o.bytes, value, 1);
    } else {
        onRegister(mut ref o, 0, wide, opcode, reg, other);
        addNumber(mut ref o.bytes, value, 4);
    }
}

// `push` and `pop` are shorter than writing registers to the frame, but need two more instructions around them.
public boolean pushes(ref Code o) { return o.saved.length > 1; }
public void pushOrPop(mut ref Code o, int opcode, int reg) {    // 80 is push, and 88 pop
    if (reg >= 8) { one(mut ref o, 65); }
    one(mut ref o, opcode + reg % 8);
}

// ---- Operands ----

long constantOf(ref emit.Native n, int a) { return n.constants[-1 - a]; }
boolean isShort(ref emit.Native n, int a) {
    return a < 0 && constantOf(ref n, a) >= -2147483648 && constantOf(ref n, a) <= 2147483647;
}

// The register that holds a cell, or -1.
int registerOf(ref emit.Native n, ref Code o, int a) {
    if (a < 0 || n.cells[a].width == 0) { return -1; }
    return orElse(get(ref o.registers, n.cells[a].offset), -1);
}

void move(mut ref Code o, int to, int from) {
    if (to != from) { onRegister(mut ref o, 0, true, 139, to, from); }
}

public void loadFrom(mut ref Code o, int reg, int base, int offset, long width) {
    if (width == 8) { onMemory(mut ref o, 0, true, 139, reg, base, offset); }
    else if (width == 4) { onMemory(mut ref o, 0, true, 99, reg, base, offset); }       // with its sign
    else { onMemory(mut ref o, 0, false, 256 + 182, reg, base, offset); }
}

public void storeTo(mut ref Code o, int reg, int base, int offset, long width) {
    if (width == 8) { onMemory(mut ref o, 0, true, 137, reg, base, offset); }
    else if (width == 4) { onMemory(mut ref o, 0, false, 137, reg, base, offset); }
    else { onMemory(mut ref o, 0, false, 136, reg, base, offset); }
}

public void fetch(ref emit.Native n, mut ref Code o, int reg, int a) {
    if (a < 0) {
        number(mut ref o, reg, constantOf(ref n, a));
        return;
    }
    int holder = registerOf(ref n, ref o, a);
    if (holder >= 0) {
        move(mut ref o, reg, holder); } else { loadFrom(mut ref o, reg, 5, n.cells[a].offset, n.cells[a].width);
    }
}

void keep(ref emit.Native n, mut ref Code o, int d, int reg) {
    int holder = registerOf(ref n, ref o, d);
    if (holder >= 0) {
        move(mut ref o, holder, reg); } else { storeTo(mut ref o, reg, 5, n.cells[d].offset, n.cells[d].width);
    }
}

// The register that already holds `a`, or `spare` after loading it there.
int inRegister(ref emit.Native n, mut ref Code o, int a, int spare) {
    int holder = registerOf(ref n, ref o, a);
    if (holder >= 0) { return holder; }
    fetch(ref n, mut ref o, spare, a);
    return spare;
}

// Where to work out `d`: in its own register, unless `b` is still needed from there.
int workplace(ref emit.Native n, ref Code o, int d, int b) {
    int holder = registerOf(ref n, ref o, d);
    if (holder < 0 || holder == registerOf(ref n, ref o, b)) { return 0; }
    return holder;
}

// `kind`: 0 add, 4 and, 5 subtract, 6 xor, 7 compare. Uses rcx if `b` has to be loaded.
void combine(ref emit.Native n, mut ref Code o, int kind, boolean wide, int reg, int b) {
    if (isShort(ref n, b)) {
        long value = constantOf(ref n, b);
        if (kind == 7 && value == 0) {
            onRegister(mut ref o, 0, wide, 133, reg, reg);      // sets the same flags, and is shorter
        } else {
            withNumber(mut ref o, wide, 129, kind, reg, value);
        }
        return;
    }
    if (b >= 0 && registerOf(ref n, ref o, b) < 0 && (n.cells[b].width == 8 || (n.cells[b].width == 4 && !wide))) {
        onMemory(mut ref o, 0, wide, kind * 8 + 3, reg, 5, n.cells[b].offset);
        return;
    }
    int other = inRegister(ref n, mut ref o, b, 1);
    onRegister(mut ref o, 0, wide, kind * 8 + 3, reg, other);
}

// The base register and offset of a place. Loads an address into `spare` if it must.
int baseOf(ref emit.Native n, mut ref Code o, ref emit.Spot s, int spare) {
    if (s.pointer) { return inRegister(ref n, mut ref o, s.cell, spare); }
    return 5;
}
int offsetOf(ref emit.Native n, ref emit.Spot s) {
    if (s.pointer) { return s.offset; }
    return n.cells[s.cell].offset + s.offset;
}

// ---- Jumps. Conditions by number: 0 overflow, 1 none, 2 below, 3 not below, 4 equal, 5 not equal, 6 not
// above, 7 above, 10 parity, 11 no parity, 12 less, 13 not less, 14 not greater, 15 greater ----

// A new label inside one operation, and the place where it is.
public int newLabel(mut ref Code o) {
    add(mut ref o.labels, -1);
    return o.labels.length - 1;
}
public void putLabel(mut ref Code o, int label) { o.labels[label] = o.bytes.length; }

// Every jump is written in its long form. `shorten` in executable.mt makes it shorter where it can.
public void jumpTo(mut ref Code o, int condition, int label) {     // condition -1 is always
    if (condition < 0) {
        one(mut ref o, 233);
    } else {
        one(mut ref o, 15);
        one(mut ref o, 128 + condition);
    }
    add(mut ref o.label_fixes, Fix { at: o.bytes.length, target: label });
    addNumber(mut ref o.bytes, 0, 4);
}

public void stopIf(mut ref Code o, int condition, int kind, int line, int a, int b) {
    if (condition >= 0) { one(mut ref o, 15); }
    one(mut ref o, 128 + condition);
    for (ref Stub s : o.stubs) {
        if (s.kind == kind && s.line == line && kind != 2) {
            add(mut ref o.label_fixes, Fix { at: o.bytes.length, target: -1 - s.at });
            addNumber(mut ref o.bytes, 0, 4);
            return;
        }
    }
    int number = o.stubs.length;
    add(mut ref o.stubs, Stub { kind: kind, line: line, at: number, a: a, b: b });
    add(mut ref o.label_fixes, Fix { at: o.bytes.length, target: -1 - number });
    addNumber(mut ref o.bytes, 0, 4);
}

public void callTo(mut ref Code o, int unit) {
    one(mut ref o, 232);
    add(mut ref o.unit_fixes, Fix { at: o.bytes.length, target: unit });
    addNumber(mut ref o.bytes, 0, 4);
}

int signedCondition(int how) {
    switch (how) {
        case 0 -> { return 4; }
        case 1 -> { return 5; }
        case 2 -> { return 12; }
        case 3 -> { return 14; }
        case 4 -> { return 15; }
        default -> { return 13; }
    }
}

void compareCells(ref emit.Native n, mut ref Code o, int a, int b) {
    int reg = inRegister(ref n, mut ref o, a, 0);
    combine(ref n, mut ref o, 7, true, reg, b);
}

void compareZero(ref emit.Native n, mut ref Code o, int a) {
    if (a < 0 || registerOf(ref n, ref o, a) >= 0) {
        int reg = inRegister(ref n, mut ref o, a, 0);
        onRegister(mut ref o, 0, true, 133, reg, reg);
        return;
    }
    mut int opcode = 131;
    if (n.cells[a].width == 1) { opcode = 128; }
    onMemory(mut ref o, 0, n.cells[a].width == 8, opcode, 7, 5, n.cells[a].offset);
    one(mut ref o, 0);
}

void keepCondition(ref emit.Native n, mut ref Code o, int d, int condition) {
    onRegister(mut ref o, 0, false, 256 + 144 + condition, 0, 0);
    onRegister(mut ref o, 0, false, 256 + 182, 0, 0);
    keep(ref n, mut ref o, d, 0);
}

// ---- One operation at a time ----

void checkedMath(ref emit.Native n, mut ref Code o, ref emit.Ins i, int kind) {
    boolean wide = i.x == 8;
    int reg = workplace(ref n, ref o, i.d, i.b);
    if (kind >= 0) {
        fetch(ref n, mut ref o, reg, i.a);
        combine(ref n, mut ref o, kind, wide, reg, i.b);
    } else if (isShort(ref n, i.b)) {
        int from = inRegister(ref n, mut ref o, i.a, reg);
        withNumber(mut ref o, wide, 105, reg, from, constantOf(ref n, i.b));
    } else {
        fetch(ref n, mut ref o, reg, i.a);
        int other = inRegister(ref n, mut ref o, i.b, 1);
        onRegister(mut ref o, 0, wide, 256 + 175, reg, other);
    }
    if (i.x == 1) {
        onRegister(mut ref o, 0, false, 129, 7, reg);
        addNumber(mut ref o.bytes, 255, 4);
        stopIf(mut ref o, 7, 0, i.line, -1, -1);
    } else {
        stopIf(mut ref o, 0, 0, i.line, -1, -1);
    }
    if (i.x == 4 && (n.cells[i.d].width != 4 || registerOf(ref n, ref o, i.d) >= 0)) {
        onRegister(mut ref o, 0, true, 99, reg, reg);
    }
    keep(ref n, mut ref o, i.d, reg);
}

void divide(ref emit.Native n, mut ref Code o, ref emit.Ins i, boolean remainder) {
    boolean wide = i.x == 8;
    boolean known = isShort(ref n, i.b) && constantOf(ref n, i.b) != 0 && constantOf(ref n, i.b) != -1;
    fetch(ref n, mut ref o, 0, i.a);
    fetch(ref n, mut ref o, 1, i.b);
    int normal = newLabel(mut ref o);
    int after = newLabel(mut ref o);
    if (!known) {
        onRegister(mut ref o, 0, true, 133, 1, 1);
        stopIf(mut ref o, 4, 1, i.line, -1, -1);
        // The processor itself would stop at the least number divided by -1.
        onRegister(mut ref o, 0, true, 131, 7, 1);
        one(mut ref o, 255);
        jumpTo(mut ref o, 5, normal);
        if (remainder) {
            onRegister(mut ref o, 0, false, 49, 2, 2);
        } else {
            onRegister(mut ref o, 0, wide, 247, 3, 0);
            stopIf(mut ref o, 0, 0, i.line, -1, -1);
        }
        jumpTo(mut ref o, -1, after);
    }
    putLabel(mut ref o, normal);
    if (wide) { one(mut ref o, 72); }
    one(mut ref o, 153);
    onRegister(mut ref o, 0, wide, 247, 7, 1);
    putLabel(mut ref o, after);
    mut int reg = 0;
    if (remainder) { reg = 2; }
    int holder = registerOf(ref n, ref o, i.d);
    if (!wide && holder >= 0) {
        onRegister(mut ref o, 0, true, 99, holder, reg);
        return;
    }
    if (!wide) { onRegister(mut ref o, 0, true, 99, reg, reg); }
    keep(ref n, mut ref o, i.d, reg);
}

// Loads a `double` into xmm register `x`.
void fetchReal(ref emit.Native n, mut ref Code o, int x, int a) {
    if (a >= 0 && registerOf(ref n, ref o, a) < 0) {
        onMemory(mut ref o, 242, false, 256 + 16, x, 5, n.cells[a].offset);
    } else {
        int reg = inRegister(ref n, mut ref o, a, 0);
        onRegister(mut ref o, 102, true, 256 + 110, x, reg);
    }
}

void keepReal(ref emit.Native n, mut ref Code o, int d) {
    int holder = registerOf(ref n, ref o, d);
    if (holder >= 0) {
        onRegister(mut ref o, 102, true, 256 + 126, 0, holder);
    } else {
        onMemory(mut ref o, 242, false, 256 + 17, 0, 5, n.cells[d].offset);
    }
}

void compareReal(ref emit.Native n, mut ref Code o, ref emit.Ins i) {
    fetchReal(ref n, mut ref o, 0, i.a);
    fetchReal(ref n, mut ref o, 1, i.b);
    // Comparing with NaN sets the same flags as `below`, so `less` is asked the other way round.
    boolean turned = i.x == 2 || i.x == 3;
    if (turned) {
        onRegister(mut ref o, 102, false, 256 + 46, 1, 0); } else { onRegister(mut ref o, 102, false, 256 + 46, 0, 1);
    }
    if (i.x == 2 || i.x == 4) {
        keepCondition(ref n, mut ref o, i.d, 7);
        return;
    }
    if (i.x == 3 || i.x == 5) {
        keepCondition(ref n, mut ref o, i.d, 3);
        return;
    }
    mut int parity = 11;
    mut int equal = 4;
    mut int both = 33;                      // and
    if (i.x == 1) {
        parity = 10;
        equal = 5;
        both = 9;                           // or
    }
    onRegister(mut ref o, 0, false, 256 + 144 + parity, 0, 0);
    onRegister(mut ref o, 0, false, 256 + 144 + equal, 0, 1);
    onRegister(mut ref o, 0, false, both, 1, 0);
    onRegister(mut ref o, 0, false, 256 + 182, 0, 0);
    keep(ref n, mut ref o, i.d, 0);
}

void toWhole(ref emit.Native n, mut ref Code o, ref emit.Ins i) {
    fetchReal(ref n, mut ref o, 0, i.a);
    onRegister(mut ref o, 242, true, 256 + 44, 0, 0);
    // The least `long` also means that the number did not fit, unless it was exactly that.
    onRegister(mut ref o, 0, true, 131, 7, 0);
    one(mut ref o, 1);
    int fine = newLabel(mut ref o);
    jumpTo(mut ref o, 1, fine);
    number(mut ref o, 1, -4332462841530417152);
    onRegister(mut ref o, 102, true, 256 + 126, 0, 2);
    onRegister(mut ref o, 0, true, 57, 1, 2);
    stopIf(mut ref o, 5, 0, i.line, -1, -1);
    putLabel(mut ref o, fine);
    fits(ref n, mut ref o, ref i);
}

// Stops unless rax fits in the type of the result.
void fits(ref emit.Native n, mut ref Code o, ref emit.Ins i) {
    if (i.x == 4) {
        onRegister(mut ref o, 0, true, 99, 1, 0);
        onRegister(mut ref o, 0, true, 57, 0, 1);
        stopIf(mut ref o, 5, 0, i.line, -1, -1);
    }
    if (i.x == 1) {
        onRegister(mut ref o, 0, true, 129, 7, 0);
        addNumber(mut ref o.bytes, 255, 4);
        stopIf(mut ref o, 7, 0, i.line, -1, -1);
    }
    keep(ref n, mut ref o, i.d, 0);
}

void copyMemory(ref emit.Native n, mut ref Code o, ref emit.Ins i) {
    int from = baseOf(ref n, mut ref o, ref i.from, 1);
    int to = baseOf(ref n, mut ref o, ref i.to, 2);
    int from_offset = offsetOf(ref n, ref i.from);
    int to_offset = offsetOf(ref n, ref i.to);
    int size = toInt(i.x);
    if (size > 64) {
        onMemory(mut ref o, 0, true, 141, 6, from, from_offset);
        onMemory(mut ref o, 0, true, 141, 7, to, to_offset);
        number(mut ref o, 1, size);
        emitBytes(mut ref o, [243, 164]);
        return;
    }
    mut int k = 0;
    for (int width : [8, 4, 1]) {
        while (k + width <= size) {
            loadFrom(mut ref o, 0, from, from_offset + k, width);
            storeTo(mut ref o, 0, to, to_offset + k, width);
            k += width;
        }
    }
}

void zeroMemory(ref emit.Native n, mut ref Code o, ref emit.Ins i) {
    int to = baseOf(ref n, mut ref o, ref i.to, 2);
    int offset = offsetOf(ref n, ref i.to);
    int size = toInt(i.x);
    if (size > 64) {
        onMemory(mut ref o, 0, true, 141, 7, to, offset);
        number(mut ref o, 1, size);
        onRegister(mut ref o, 0, false, 49, 0, 0);
        emitBytes(mut ref o, [243, 170]);
        return;
    }
    onRegister(mut ref o, 0, false, 49, 0, 0);
    mut int k = 0;
    for (int width : [8, 4, 1]) {
        while (k + width <= size) {
            storeTo(mut ref o, 0, to, offset + k, width);
            k += width;
        }
    }
}

void passArguments(ref emit.Native n, mut ref Code o, ref List<int> args) {
    for (int k = 0; k < args.length; k++) {
        if (isShort(ref n, args[k])) {
            onMemory(mut ref o, 0, true, 199, 0, 4, 8 * k);
            addNumber(mut ref o.bytes, constantOf(ref n, args[k]), 4);
        } else {
            int reg = inRegister(ref n, mut ref o, args[k], 0);
            storeTo(mut ref o, reg, 4, 8 * k, 8);
        }
    }
}

void systemCall(ref emit.Native n, mut ref Code o, ref emit.Ins i) {
    List<int> places = [0, 7, 6, 2, 10, 8, 9];
    for (int k = 0; k < i.args.length; k++) { fetch(ref n, mut ref o, places[k], i.args[k]); }
    if (!o.linux) {                         // macOS numbers them from 2^25, and reports errors in the carry flag
        onRegister(mut ref o, 0, true, 129, 0, 0);
        addNumber(mut ref o.bytes, 33554432, 4);
    }
    emitBytes(mut ref o, [15, 5]);
    if (!o.linux) {
        emitBytes(mut ref o, [115, 3]);
        onRegister(mut ref o, 0, true, 247, 3, 0);
    }
    keep(ref n, mut ref o, i.d, 0);
}

void wrapMath(ref emit.Native n, mut ref Code o, ref emit.Ins i) {
    fetch(ref n, mut ref o, 0, i.a);
    if (i.x == 0) {
        int other = inRegister(ref n, mut ref o, i.b, 1);
        onRegister(mut ref o, 0, true, 256 + 175, 0, other);
    }
    if (i.x == 1) { combine(ref n, mut ref o, 6, true, 0, i.b); }
    if (i.x == 2) { combine(ref n, mut ref o, 4, true, 0, i.b); }
    if (i.x == 3) {
        fetch(ref n, mut ref o, 1, i.b);
        onRegister(mut ref o, 0, true, 211, 5, 0);
    }
    keep(ref n, mut ref o, i.d, 0);
}

void itemAddress(ref emit.Native n, mut ref Code o, ref emit.Ins i) {
    int reg = workplace(ref n, ref o, i.d, i.b);
    fetch(ref n, mut ref o, reg, i.a);
    mut int shift = -1;
    for (int k = 0; k < 7; k++) {
        if (i.x == slicePower(k)) { shift = k; }
    }
    if (shift > 0) {
        onRegister(mut ref o, 0, true, 193, 4, reg);
        one(mut ref o, shift);
    } else if (shift < 0) {
        withNumber(mut ref o, true, 105, reg, reg, i.x);
    }
    combine(ref n, mut ref o, 0, true, reg, i.b);
    keep(ref n, mut ref o, i.d, reg);
}

long slicePower(int k) {
    mut long power = 1;
    for (int i = 0; i < k; i++) { power *= 2; }
    return power;
}

public void oneOperation(ref emit.Native n, mut ref Code o, ref emit.Ins i) {
    switch (ref i.op) {
        case Set -> {
            int holder = registerOf(ref n, ref o, i.d);
            if (holder >= 0) {
                fetch(ref n, mut ref o, holder, i.a);
            } else {
                int reg = inRegister(ref n, mut ref o, i.a, 0);
                keep(ref n, mut ref o, i.d, reg);
            }
        }
        case Load -> {
            int base = baseOf(ref n, mut ref o, ref i.from, 1);
            int reg = workplace(ref n, ref o, i.d, -1);
            loadFrom(mut ref o, reg, base, offsetOf(ref n, ref i.from), i.x);
            keep(ref n, mut ref o, i.d, reg);
        }
        case Store -> {
            int base = baseOf(ref n, mut ref o, ref i.to, 1);
            int reg = inRegister(ref n, mut ref o, i.a, 0);
            storeTo(mut ref o, reg, base, offsetOf(ref n, ref i.to), i.x);
        }
        case Copy -> { copyMemory(ref n, mut ref o, ref i); }
        case Zero -> { zeroMemory(ref n, mut ref o, ref i); }
        case Address -> {
            int base = baseOf(ref n, mut ref o, ref i.from, 1);
            int reg = workplace(ref n, ref o, i.d, -1);
            onMemory(mut ref o, 0, true, 141, reg, base, offsetOf(ref n, ref i.from));
            keep(ref n, mut ref o, i.d, reg);
        }
        case Global -> {
            int reg = workplace(ref n, ref o, i.d, -1);
            addressOf(mut ref o, reg, -1 - toInt(i.x));
            keep(ref n, mut ref o, i.d, reg);
        }
        case Text -> {
            int reg = workplace(ref n, ref o, i.d, -1);
            addressOf(mut ref o, reg, toInt(i.x));
            keep(ref n, mut ref o, i.d, reg);
        }
        case UnitAddress -> {
            emitBytes(mut ref o, [72, 141, 5]);
            add(mut ref o.unit_fixes, Fix { at: o.bytes.length, target: toInt(i.x) });
            addNumber(mut ref o.bytes, 0, 4);
            keep(ref n, mut ref o, i.d, 0);
        }
        case Item -> { itemAddress(ref n, mut ref o, ref i); }
        case Bounds -> {
            compareCells(ref n, mut ref o, i.a, i.b);
            stopIf(mut ref o, 3, 2, i.line, i.a, i.b);
        }
        case Add -> { checkedMath(ref n, mut ref o, ref i, 0); }
        case Subtract -> { checkedMath(ref n, mut ref o, ref i, 5); }
        case Multiply -> { checkedMath(ref n, mut ref o, ref i, -1); }
        case Divide -> { divide(ref n, mut ref o, ref i, false); }
        case Remainder -> { divide(ref n, mut ref o, ref i, true); }
        case Wrap -> { wrapMath(ref n, mut ref o, ref i); }
        case Real -> {
            fetchReal(ref n, mut ref o, 0, i.a);
            fetchReal(ref n, mut ref o, 1, i.b);
            List<int> kinds = [88, 92, 89, 94];
            onRegister(mut ref o, 242, false, 256 + kinds[toInt(i.x)], 0, 1);
            keepReal(ref n, mut ref o, i.d);
        }
        case RealRemainder -> {
            fetch(ref n, mut ref o, 1, i.b);
            fetch(ref n, mut ref o, 0, i.a);
            one(mut ref o, 81);
            emitBytes(mut ref o, [221, 4, 36]);             // onto the stack of the old number unit
            onMemory(mut ref o, 0, true, 137, 0, 4, 0);
            emitBytes(mut ref o, [221, 4, 36]);
            emitBytes(mut ref o, [217, 248, 223, 224, 246, 196, 4, 117, 247]);      // until it is complete
            emitBytes(mut ref o, [221, 217, 221, 28, 36, 88]);
            keep(ref n, mut ref o, i.d, 0);
        }
        case RealNegate -> {
            fetch(ref n, mut ref o, 0, i.a);
            onRegister(mut ref o, 0, true, 256 + 186, 7, 0);
            one(mut ref o, 63);
            keep(ref n, mut ref o, i.d, 0);
        }
        case Compare -> {
            compareCells(ref n, mut ref o, i.a, i.b);
            keepCondition(ref n, mut ref o, i.d, signedCondition(toInt(i.x)));
        }
        case RealCompare -> { compareReal(ref n, mut ref o, ref i); }
        case Not -> {
            fetch(ref n, mut ref o, 0, i.a);
            onRegister(mut ref o, 0, false, 131, 6, 0);
            one(mut ref o, 1);
            keep(ref n, mut ref o, i.d, 0);
        }
        case ToReal -> {
            fetch(ref n, mut ref o, 0, i.a);
            onRegister(mut ref o, 242, true, 256 + 42, 0, 0);
            keepReal(ref n, mut ref o, i.d);
        }
        case ToWhole -> { toWhole(ref n, mut ref o, ref i); }
        case Fit -> {
            fetch(ref n, mut ref o, 0, i.a);
            fits(ref n, mut ref o, ref i);
        }
        case Label -> { putLabel(mut ref o, toInt(i.x)); }
        case Jump -> { jumpTo(mut ref o, -1, toInt(i.x)); }
        case JumpIf -> {
            compareZero(ref n, mut ref o, i.a);
            jumpTo(mut ref o, 5, toInt(i.x));
        }
        case JumpUnless -> {
            compareZero(ref n, mut ref o, i.a);
            jumpTo(mut ref o, 4, toInt(i.x));
        }
        case JumpCompare -> {
            compareCells(ref n, mut ref o, i.a, i.b);
            jumpTo(mut ref o, signedCondition(i.d), toInt(i.x));
        }
        case Call -> {
            passArguments(ref n, mut ref o, ref i.args);
            callTo(mut ref o, toInt(i.x));
            if (i.d >= 0) { keep(ref n, mut ref o, i.d, 0); }
        }
        case CallAddress -> {
            passArguments(ref n, mut ref o, ref i.args);
            fetch(ref n, mut ref o, 0, i.a);
            onRegister(mut ref o, 0, false, 255, 2, 0);
        }
        case System -> { systemCall(ref n, mut ref o, ref i); }
        case CopyBytes -> {
            fetch(ref n, mut ref o, 7, i.d);
            fetch(ref n, mut ref o, 6, i.a);
            fetch(ref n, mut ref o, 1, i.b);
            emitBytes(mut ref o, [243, 164]);
        }
        case Fill -> {
            fetch(ref n, mut ref o, 7, i.d);
            fetch(ref n, mut ref o, 0, i.a);
            fetch(ref n, mut ref o, 1, i.b);
            emitBytes(mut ref o, [243, 170]);
        }
        case Return -> {
            if (i.a >= 0) { fetch(ref n, mut ref o, 0, i.a); }
            int count = o.saved.length;
            if (pushes(ref o)) {
                onMemory(mut ref o, 0, true, 141, 4, 5, o.saved_at - 8 * (count - 1));
                for (int k = count - 1; k >= 0; k--) { pushOrPop(mut ref o, 88, o.saved[k]); }
            } else {
                for (int k = 0; k < count; k++) { loadFrom(mut ref o, o.saved[k], 5, o.saved_at - 8 * k, 8); }
            }
            emitBytes(mut ref o, [201, 195]);
        }
    }
}
