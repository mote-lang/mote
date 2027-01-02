// Native code, part 1: the simple operations that a function becomes, and the values in its frame.

import syntax;
import typing;
import check/checker;

// ---- Native code, part 1: from the checked program to simple operations ----
// Each function becomes a list of operations on cells. A cell is a place in the function's frame: a
// number of 1, 4 or 8 bytes, or a block of memory that holds a larger value. A number in a cell is
// always complete: an `int` is a valid `long` too. Operands below 0 are constants.
//
// `owned` lists the values that own memory and have to be freed.

public enum Op {
    Set,            // d = a
    Load,           // d = `x` bytes at `from`
    Store,          // `x` bytes at `to` = a
    Copy,           // `x` bytes from `from` to `to`
    Zero,           // `x` bytes at `to`
    Address,        // d = the address of `from`
    Global,         // d = the address of global number `x`
    Text,           // d = the address of the text at `x` in the data
    UnitAddress,    // d = the address of unit `x`
    Item,           // d = b + a * x
    Bounds,         // stops unless 0 <= a < b. `x` is 0 for a position, or the unit to call for a shift
    Add, Subtract, Multiply, Divide, Remainder,     // checked, for numbers of `x` bytes
    Wrap,           // d = a and b without checks; `x` is 0 multiply, 1 xor, 2 and, 3 shift right, 4 or, 5 shift
                    // left, 6 shift right and keep the sign, 7 the lower 4 bytes of a with their sign
    Real,           // d = a and b as `double`; `x` is 0 add, 1 subtract, 2 multiply, 3 divide
    RealRemainder,
    RealNegate,
    Compare,        // d = a and b compared; `x` is 0 ==, 1 !=, 2 <, 3 <=, 4 >, 5 >=
    RealCompare,
    Not,
    ToReal,
    ToWhole,        // stops unless the result fits in `x` bytes
    Fit,            // the same, from a whole number
    Label,          // number `x`
    Jump,
    JumpIf,         // to `x` if a is true
    JumpUnless,
    JumpCompare,    // to `x` if a and b compare as d says
    Call,           // d = the result of unit `x`, or -1 if there is none
    CallAddress,    // calls the address a
    System,         // d = the result of a system call
    CopyBytes,      // d = to, a = from, b = how many
    Fill,           // d = to, a = the byte, b = how many
    Return,         // a, unless it is -1
}

public struct Spot {       // a place in memory: inside a cell, or behind the address that is in a cell
    int cell;
    boolean pointer;
    int offset;
}

public struct Ins {
    Op op;
    int d;
    int a;
    int b;
    long x;
    Spot to;
    Spot from;
    int line;
    int depth;                  // how many loops it is in
    List<int> args;
}

public struct Cell {
    int width;                  // 1, 4 or 8, or 0 for a block
    int size;
    int offset;                 // from the base of the frame
    boolean addressed;          // something may hold its address, so it must stay in memory
    boolean temporary;
}

public struct NativeVar { String name; int type; Spot spot; }
public struct NativeOwned { Spot spot; int type; }     // type 0 once something took it

// Something that becomes one function in the executable: a function of the program or the runtime, or
// one that drops or copies a type.
public struct Unit { String kind; int id; int which; }

public struct Native {
    checker.Checker c;
    boolean linux;
    boolean arm;
    List<NativeVar> vars;
    List<NativeOwned> owned;
    List<Cell> cells;
    List<long> constants;
    List<Ins> code;
    int frame;                  // bytes in use now
    int most;                   // and at most
    int labels;
    int body;
    int loop;                   // `owned` items from here on belong to the body of the nearest loop
    int again;                  // labels
    int after;
    int leave;
    int depth;
    int line;                   // 0 in the runtime, whose lines mean nothing to anyone
    boolean quiet;
    int current;
    Spot result;
    List<Unit> units;
    Map<String, int> unit_ids;
    Map<String, int> texts;
    List<byte> data;
}

public Spot noSpot() { return Spot { cell: -1, pointer: false, offset: 0 }; }
public Spot inCell(int cell) { return Spot { cell: cell, pointer: false, offset: 0 }; }
public Spot behind(int cell, int offset) { return Spot { cell: cell, pointer: true, offset: offset }; }
public Spot moved(ref Spot s, int by) { return Spot { cell: s.cell, pointer: s.pointer, offset: s.offset + by }; }

public void op(mut ref Native n, Op what, int d, int a, int b, long x) {
    add(mut ref n.code, Ins {
        op: what, d: d, a: a, b: b, x: x, to: noSpot(), from: noSpot(), line: n.line, depth: n.depth, args: []
    });
}

public void opMemory(mut ref Native n, Op what, int d, int a, long x, ref Spot to, ref Spot from) {
    add(mut ref n.code, Ins {
        op: what, d: d, a: a, b: -1, x: x, to: copy(ref to), from: copy(ref from), line: n.line, depth: n.depth,
        args: []
    });
}

public int newCell(mut ref Native n, int width, int size, boolean temporary) {
    n.frame += (size + 7) / 8 * 8;
    if (n.frame > n.most) { n.most = n.frame; }
    add(mut ref n.cells, Cell { width: width, size: size, offset: -n.frame, addressed: false, temporary: temporary });
    return n.cells.length - 1;
}

public int newTemp(mut ref Native n) { return newCell(mut ref n, 8, 8, true); }

public int constant(mut ref Native n, long value) {
    add(mut ref n.constants, value);
    return -n.constants.length;
}

public int newLabel(mut ref Native n) {
    n.labels += 1;
    return n.labels;
}

public void label(mut ref Native n, int l) { op(mut ref n, Op.Label, -1, -1, -1, l); }
public void jump(mut ref Native n, int l) { op(mut ref n, Op.Jump, -1, -1, -1, l); }

// d = a. If the last operation made `a`, it makes `d` instead.
public void set(mut ref Native n, int d, int a) {
    int last = n.code.length - 1;
    if (a >= 0 && last >= 0 && n.cells[a].temporary && n.code[last].d == a && n.code[last].op != Op.JumpCompare
        && n.code[last].op != Op.CopyBytes && n.code[last].op != Op.Fill) {
        n.code[last].d = d;
        return;
    }
    op(mut ref n, Op.Set, d, a, -1, 0);
}

// ---- How values lie in memory. See also runtime/runtime.mt ----

public int widthOf(int type) {
    switch (type) {
        case 1 -> { return 4; }
        case 2 -> { return 8; }
        case 3 -> { return 8; }
        case 4 -> { return 1; }
        case 5 -> { return 1; }
        default -> { return 0; }
    }
}

int alignOf(ref syntax.Tree p, ref Native n, int type) {
    if (typing.isCopied(type)) { return widthOf(type); }
    if (typing.kindOf(ref n.c.types, type) != "struct") { return 8; }
    mut int most = 1;
    for (ref syntax.Param f : p.decls[n.c.types.rows[type].decl].params) {
        int align = alignOf(ref p, ref n, n.c.types.written[f.type]);
        if (align > most) { most = align; }
    }
    return most;
}

public int roundUp(int size, int align) { return (size + align - 1) / align * align; }

// The size of the first `count` values from this list of types, with the gaps between them, if one of
// type `next` follows.
public int spaceOf(ref syntax.Tree p, ref Native n, ref List<int> types, int count, int next) {
    mut int size = 0;
    for (int i = 0; i < count; i++) {
        size = roundUp(size, alignOf(ref p, ref n, types[i])) + sizeOf(ref p, ref n, types[i]);
    }
    if (next == 0) { return roundUp(size, 8); }
    return roundUp(size, alignOf(ref p, ref n, next));
}

public List<int> fieldTypes(ref syntax.Tree p, ref Native n, int type) {
    mut List<int> types = [];
    for (ref syntax.Param f : p.decls[n.c.types.rows[type].decl].params) {
        add(mut ref types, n.c.types.written[f.type]);
    }
    return types;
}

public List<int> caseTypes(ref syntax.Tree p, ref Native n, int type, int which) {
    mut List<int> types = [];
    for (int i = 0; i < typing.caseSize(ref p, ref n.c.types, type, which); i++) {
        add(mut ref types, typing.caseValue(ref p, ref n.c.types, type, which, i));
    }
    return types;
}

// A type that contains itself is never asked for here, except behind a block of its own.
public int sizeOf(ref syntax.Tree p, ref Native n, int type) {
    if (typing.isCopied(type)) { return widthOf(type); }
    String kind = typing.kindOf(ref n.c.types, type);
    if (kind == "String" || kind == "List") { return 16; }
    if (kind == "Map") { return 40; }
    if (kind == "struct") {
        List<int> types = fieldTypes(ref p, ref n, type);
        int size = roundUp(spaceOf(ref p, ref n, ref types, types.length, 4), alignOf(ref p, ref n, type));
        if (size == 0) { return 1; }
        return size;
    }
    if (orElse(get(ref n.c.types.boxed, type), false)) { return 16; }
    mut int most = 0;
    for (int i = 0; i < typing.caseCount(ref p, ref n.c.types, type); i++) {
        List<int> types = caseTypes(ref p, ref n, type, i);
        int size = spaceOf(ref p, ref n, ref types, types.length, 0);
        if (size > most) { most = size; }
    }
    return 8 + most;
}

public boolean nativeHolds(ref syntax.Tree p, mut ref Native n, int type) {
    return typing.holdsMemory(ref p, mut ref n.c.types, type);
}
public boolean nativeBoxed(ref syntax.Tree p, mut ref Native n, int type) {
    return typing.isBoxed(ref p, mut ref n.c.types, type);
}

// Value `k` of a case. The values follow the tag, or lie in a block whose address follows it.
public Spot caseSpot(ref syntax.Tree p, mut ref Native n, int type, int which, int k, ref Spot base) {
    List<int> types = caseTypes(ref p, ref n, type, which);
    int offset = spaceOf(ref p, ref n, ref types, k, types[k]);
    if (nativeBoxed(ref p, mut ref n, type)) {
        int block = newTemp(mut ref n);
        opMemory(mut ref n, Op.Load, block, -1, 8, noSpot(), moved(ref base, 8));
        return behind(block, offset);
    }
    return moved(ref base, 8 + offset);
}

public int blockSize(ref syntax.Tree p, ref Native n, int type, int which) {
    List<int> types = caseTypes(ref p, ref n, type, which);
    return spaceOf(ref p, ref n, ref types, types.length, 0);
}

// ---- Reading and writing memory ----

public int load(ref syntax.Tree p, mut ref Native n, ref Spot from, int type) {
    if (typing.isCopied(type)) {
        int t = newTemp(mut ref n);
        if (!from.pointer && n.cells[from.cell].width > 0) {
            op(mut ref n, Op.Set, t, from.cell, -1, 0);
        } else {
            opMemory(mut ref n, Op.Load, t, -1, widthOf(type), noSpot(), ref from);
        }
        return t;
    }
    int size = sizeOf(ref p, ref n, type);
    int block = newCell(mut ref n, 0, size, false);
    opMemory(mut ref n, Op.Copy, -1, -1, size, inCell(block), ref from);
    return block;
}

public void store(ref syntax.Tree p, mut ref Native n, ref Spot to, int type, int value) {
    if (typing.isCopied(type)) {
        if (!to.pointer && n.cells[to.cell].width > 0) {
            set(mut ref n, to.cell, value);
        } else {
            opMemory(mut ref n, Op.Store, -1, value, widthOf(type), ref to, noSpot());
        }
    } else if (type != 6 && type != 0) {
        opMemory(mut ref n, Op.Copy, -1, -1, sizeOf(ref p, ref n, type), ref to, inCell(value));
    }
}

public int loadPart(mut ref Native n, ref Spot from, int offset, int width) {
    int t = newTemp(mut ref n);
    opMemory(mut ref n, Op.Load, t, -1, width, noSpot(), moved(ref from, offset));
    return t;
}

public void storePart(mut ref Native n, ref Spot to, int offset, int width, int value) {
    opMemory(mut ref n, Op.Store, -1, value, width, moved(ref to, offset), noSpot());
}

public void zero(ref syntax.Tree p, mut ref Native n, ref Spot to, int type) {
    opMemory(mut ref n, Op.Zero, -1, -1, sizeOf(ref p, ref n, type), ref to, noSpot());
}

public int addressOf(mut ref Native n, ref Spot s) {
    if (s.pointer && s.offset == 0) { return s.cell; }
    if (!s.pointer) { n.cells[s.cell].addressed = true; }
    int t = newTemp(mut ref n);
    opMemory(mut ref n, Op.Address, t, -1, 0, noSpot(), ref s);
    return t;
}

// A place in memory for a value, so that it has an address.
public int addressOfValue(mut ref Native n, int value, int type) {
    if (!typing.isCopied(type)) { return addressOf(mut ref n, inCell(value)); }
    int cell = newCell(mut ref n, widthOf(type), 8, false);
    op(mut ref n, Op.Set, cell, value, -1, 0);
    return addressOf(mut ref n, inCell(cell));
}

// A variable or a result of this type: a cell for a number, or a block.
public int cellFor(ref syntax.Tree p, mut ref Native n, int type) {
    if (typing.isCopied(type)) { return newCell(mut ref n, widthOf(type), 8, false); }
    return newCell(mut ref n, 0, sizeOf(ref p, ref n, type), false);
}

// ---- Units and calls ----

public int unitFor(mut ref Native n, String kind, int id, int which) {
    String key = kind + " " + toString(id) + " " + toString(which);
    switch (ref n.unit_ids[key]) {
        case Some(known) -> { return known; }
        case None -> { put(mut ref n.unit_ids, key, n.units.length); }
    }
    add(mut ref n.units, Unit { kind: kind, id: id, which: which });
    return n.units.length - 1;
}

public int runtimeUnit(mut ref Native n, ref String name) {
    int f = orStop(get(ref n.c.functions, ref name), "the runtime has every function that is asked for");
    return unitFor(mut ref n, "function", f, 0);
}

int dropUnit(mut ref Native n, int type) {
    if (type == 7) { return runtimeUnit(mut ref n, "$dropText"); }
    return unitFor(mut ref n, "drop", type, 0);
}

int copyUnit(mut ref Native n, int type) {
    if (type == 7) { return runtimeUnit(mut ref n, "$copyText"); }
    return unitFor(mut ref n, "copy", type, 0);
}

public int unitAddress(mut ref Native n, int unit) {
    int t = newTemp(mut ref n);
    op(mut ref n, Op.UnitAddress, t, -1, -1, unit);
    return t;
}

// The address of the function that drops or copies one value, or 0 if there is nothing to do.
public int dropAddress(ref syntax.Tree p, mut ref Native n, int type) {
    if (!nativeHolds(ref p, mut ref n, type)) { return constant(mut ref n, 0); }
    int unit = dropUnit(mut ref n, type);
    return unitAddress(mut ref n, unit);
}

public int copyAddress(ref syntax.Tree p, mut ref Native n, int type) {
    if (!nativeHolds(ref p, mut ref n, type)) { return constant(mut ref n, 0); }
    int unit = copyUnit(mut ref n, type);
    return unitAddress(mut ref n, unit);
}

// Calls a unit. A larger result is written where the first argument says, so its block is made here.
public int callUnit(ref syntax.Tree p, mut ref Native n, int unit, ref List<int> given, int type) {
    mut List<int> args = copy(ref given);
    mut int result = -1;
    if (typing.isCopied(type)) {
        result = newTemp(mut ref n);
    } else if (type != 6) {
        result = cellFor(ref p, mut ref n, type);
        insert(mut ref args, 0, addressOf(mut ref n, inCell(result)));
    }
    mut int d = -1;
    if (typing.isCopied(type)) { d = result; }
    add(mut ref n.code, Ins {
        op: Op.Call, d: d, a: -1, b: -1, x: unit, to: noSpot(), from: noSpot(), line: n.line, depth: n.depth, args: args
    });
    return result;
}

public int callRuntime(ref syntax.Tree p, mut ref Native n, ref String name, ref List<int> args, int type) {
    int unit = runtimeUnit(mut ref n, ref name);
    return callUnit(ref p, mut ref n, unit, ref args, type);
}

// ---- Values that own memory ----

public void nativeOwn(ref syntax.Tree p, mut ref Native n, ref Spot spot, int type) {
    if (nativeHolds(ref p, mut ref n, type)) {
        add(mut ref n.owned, NativeOwned { spot: copy(ref spot), type: type });
    }
}

public void nativeTaken(mut ref Native n, int cell) {
    for (int i = n.owned.length - 1; i >= 0; i--) {
        if (n.owned[i].spot.cell == cell && !n.owned[i].spot.pointer && n.owned[i].type != 0) {
            n.owned[i].type = 0;
            return;
        }
    }
}

public void dropSpot(ref syntax.Tree p, mut ref Native n, ref Spot spot, int type) {
    int address = addressOf(mut ref n, ref spot);
    int unit = dropUnit(mut ref n, type);
    callUnit(ref p, mut ref n, unit, [address], 6);
}

public void nativeDropFrom(ref syntax.Tree p, mut ref Native n, int first) {
    for (int i = n.owned.length - 1; i >= first; i--) {
        int type = n.owned[i].type;
        if (type != 0) {
            Spot spot = copy(ref n.owned[i].spot);
            dropSpot(ref p, mut ref n, ref spot, type);
        }
    }
}

public void nativeRelease(ref syntax.Tree p, mut ref Native n, int first) {
    nativeDropFrom(ref p, mut ref n, first);
    while (n.owned.length > first) { removeLast(mut ref n.owned); }
}

// A new value, which this statement owns until something takes it.
public int fresh2(ref syntax.Tree p, mut ref Native n, int value, int type) {
    if (!typing.isCopied(type)) { nativeOwn(ref p, mut ref n, inCell(value), type); }
    return value;
}

public void copyInto(ref syntax.Tree p, mut ref Native n, ref Spot to, ref Spot from, int type) {
    if (nativeHolds(ref p, mut ref n, type)) {
        int a = addressOf(mut ref n, ref to);
        int b = addressOf(mut ref n, ref from);
        int unit = copyUnit(mut ref n, type);
        callUnit(ref p, mut ref n, unit, [a, b], 6);
    } else {
        opMemory(mut ref n, Op.Copy, -1, -1, sizeOf(ref p, ref n, type), ref to, ref from);
    }
}

public int copyValue(ref syntax.Tree p, mut ref Native n, ref Spot from, int type) {
    if (!nativeHolds(ref p, mut ref n, type)) { return load(ref p, mut ref n, ref from, type); }
    int to = cellFor(ref p, mut ref n, type);
    copyInto(ref p, mut ref n, inCell(to), ref from, type);
    return to;
}

// Writes an enum value with these contents.
public void makeInto(ref syntax.Tree p, mut ref Native n, ref Spot to, int type, int which, ref List<int> values) {
    int fixed = constant(mut ref n, which);
    storePart(mut ref n, ref to, 0, 4, fixed);
    if (values.length > 0 && nativeBoxed(ref p, mut ref n, type)) {
        int size = constant(mut ref n, blockSize(ref p, ref n, type, which));
        int block = callRuntime(ref p, mut ref n, "$allocate", [size], 2);
        storePart(mut ref n, ref to, 8, 8, block);
    }
    for (int k = 0; k < values.length; k++) {
        Spot place = caseSpot(ref p, mut ref n, type, which, k, ref to);
        int value = typing.caseValue(ref p, ref n.c.types, type, which, k);
        store(ref p, mut ref n, ref place, value, values[k]);
    }
}

public int makeCase(ref syntax.Tree p, mut ref Native n, int type, int which, ref List<int> values) {
    int block = cellFor(ref p, mut ref n, type);
    makeInto(ref p, mut ref n, inCell(block), type, which, ref values);
    return block;
}

// Takes the only value out of a case of an `Option` or a `Result`, and leaves zeros.
public int takeCase(ref syntax.Tree p, mut ref Native n, int type, int which, ref Spot from) {
    int value_type = typing.caseValue(ref p, ref n.c.types, type, which, 0);
    Spot place = caseSpot(ref p, mut ref n, type, which, 0, ref from);
    int value = load(ref p, mut ref n, ref place, value_type);
    if (nativeBoxed(ref p, mut ref n, type)) {
        int size = constant(mut ref n, blockSize(ref p, ref n, type, which));
        callRuntime(ref p, mut ref n, "$free", [place.cell, size], 6);
    }
    zero(ref p, mut ref n, ref from, type);
    return value;
}
