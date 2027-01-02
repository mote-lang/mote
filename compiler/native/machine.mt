// Native code, part 2: what the instructions of both processors need. x86.mt and arm64.mt write them.

import native/emit;

public struct Fix { int at; int target; }          // 4 bytes that must become the distance to a label or a unit

// Code that stops the program. The kinds: 0 overflow, 1 division by zero, 2 bad index, 3 too many calls, 4 bad shift.
public struct Stub { int kind; int line; int at; int a; int b; }

public struct Code {
    boolean linux;
    boolean arm;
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
    int frame;                              // the size of the frame, on ARM
    boolean far;                            // the function is so large that some jumps on ARM need two instructions
    int shift_unit;                         // the function that stops after a bad shift
    int last_label;                         // where the last label is, on ARM
    int copy_at;                            // where the code is that copies and fills memory, on ARM
    int fill_at;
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

// Replaces 4 bytes.
public void putNumber(mut ref List<byte> out, int at, long value) {
    mut List<byte> bytes = [];
    addNumber(mut ref bytes, value, 4);
    for (int i = 0; i < 4; i++) { out[at + i] = bytes[i]; }
}

// ---- Cells and labels ----

public long constantOf(ref emit.Native n, int a) { return n.constants[-1 - a]; }

// The register that holds a cell, or -1.
public int registerOf(ref emit.Native n, ref Code o, int a) {
    if (a < 0 || n.cells[a].width == 0) { return -1; }
    return orElse(get(ref o.registers, n.cells[a].offset), -1);
}

// A new label inside one operation, and the place where it is.
public int newLabel(mut ref Code o) {
    add(mut ref o.labels, -1);
    return o.labels.length - 1;
}
public void putLabel(mut ref Code o, int label) { o.labels[label] = o.bytes.length; }


public long slicePower(int k) {
    mut long power = 1;
    for (int i = 0; i < k; i++) { power *= 2; }
    return power;
}

void weigh(mut ref Map<int, long> weights, ref emit.Native n, int a, int depth) {
    if (a < 0 || n.cells[a].width == 0) { return; }
    mut long by = 1;
    for (int i = 0; i < depth && i < 5; i++) { by *= 8; }
    int offset = n.cells[a].offset;
    put(mut ref weights, offset, orElse(get(ref weights, offset), 0) + by);
}

// Gives a register to the cells that are used most. Cells at the same offset are never in use at the same
// time, so they share it.
public void chooseRegisters(ref emit.Native n, mut ref Code o, ref List<int> free) {
    mut Map<int, long> weights = Map {};
    for (ref emit.Ins i : n.code) {
        if (i.op != emit.Op.JumpCompare) { weigh(mut ref weights, ref n, i.d, i.depth); }
        weigh(mut ref weights, ref n, i.a, i.depth);
        weigh(mut ref weights, ref n, i.b, i.depth);
        if (i.to.pointer) { weigh(mut ref weights, ref n, i.to.cell, i.depth); }
        if (i.from.pointer) { weigh(mut ref weights, ref n, i.from.cell, i.depth); }
        for (int a : i.args) { weigh(mut ref weights, ref n, a, i.depth); }
    }
    for (ref emit.Cell c : n.cells) {            // these have to stay in memory
        if (c.width == 0 || c.addressed) {
            for (int at = c.offset; at < c.offset + c.size; at += 8) { put(mut ref weights, at, 0); }
        }
    }
    for (int reg : free) {
        mut long most = 2;
        mut int best = 0;
        for (int offset : keys(ref weights)) {
            long weight = orElse(get(ref weights, offset), 0);
            if (weight > most) {
                most = weight;
                best = offset;
            }
        }
        if (most == 2) { return; }
        put(mut ref weights, best, 0);
        put(mut ref o.registers, best, reg);
        add(mut ref o.saved, reg);
    }
}
