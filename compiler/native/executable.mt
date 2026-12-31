// Native code, part 2: whole functions, and the executable file around them.

import messages;
import syntax;
import typing;
import check/checker;
import native/emit;
import native/x86;
import native/units;

// ---- Whole functions ----

void weigh(mut ref Map<int, long> weights, ref emit.Native n, int a, int depth) {
    if (a < 0 || n.cells[a].width == 0) { return; }
    mut long by = 1;
    for (int i = 0; i < depth && i < 5; i++) { by *= 8; }
    int offset = n.cells[a].offset;
    put(mut ref weights, offset, orElse(get(ref weights, offset), 0) + by);
}

// Gives a register to the cells that are used most. Cells at the same offset are never in use at the same
// time, so they share it.
void chooseRegisters(ref emit.Native n, mut ref x86.Code o) {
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
    for (int reg : [3, 12, 13, 14, 15]) {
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

void assemble(ref emit.Native n, mut ref x86.Code o, int unit, int too_deep, ref List<int> stop_units) {
    o.labels = [];
    for (int i = 0; i <= n.labels; i++) { add(mut ref o.labels, -1); }
    o.label_fixes = [];
    o.stubs = [];
    o.registers = Map {};
    o.saved = [];
    chooseRegisters(ref n, mut ref o);
    mut int most_args = 0;
    for (ref emit.Ins i : n.code) {
        if (i.args.length > most_args && i.op != emit.Op.System) { most_args = i.args.length; }
    }
    o.saved_at = -n.most - 8;
    int size = emit.roundUp(n.most + 8 * o.saved.length + 8 * most_args, 16);
    o.units[unit] = o.bytes.length;
    x86.emitBytes(mut ref o, [85, 72, 137, 229]);
    if (!n.quiet) {
        x86.onMemory(mut ref o, 0, true, 141, 0, 4, -size);
        x86.number(mut ref o, 1, x86.globalBase(o.linux));
        x86.onMemory(mut ref o, 0, true, 59, 0, 1, 0);
        x86.stopIf(mut ref o, 2, 3, too_deep, -1, -1);
    }
    if (size > 0) {
        x86.onRegister(mut ref o, 0, true, 129, 5, 4);
        x86.addNumber(mut ref o.bytes, size, 4);
    }
    for (int k = 0; k < o.saved.length; k++) { x86.storeTo(mut ref o, o.saved[k], 5, o.saved_at - 8 * k, 8); }
    for (ref emit.Cell c : n.cells) {
        if (c.offset > 0 && has(ref o.registers, c.offset)) {
            x86.loadFrom(mut ref o, orElse(get(ref o.registers, c.offset), 0), 5, c.offset, c.width);
        }
    }
    for (ref emit.Ins i : n.code) { x86.oneOperation(ref n, mut ref o, ref i); }

    // The stubs, which push what the runtime needs to know and call it.
    List<x86.Stub> stubs = copy(ref o.stubs);
    mut List<int> stub_at = [];
    for (ref x86.Stub s : stubs) {
        add(mut ref stub_at, o.bytes.length);
        if (s.kind == 2) {
            x86.fetch(ref n, mut ref o, 2, s.b);
            x86.fetch(ref n, mut ref o, 0, s.a);
            x86.emitBytes(mut ref o, [82, 80]);
        }
        x86.one(mut ref o, 104);
        x86.addNumber(mut ref o.bytes, s.line, 4);
        x86.callTo(mut ref o, stop_units[s.kind]);
    }
    for (int k = 0; k < o.label_fixes.length; k++) {
        int at = o.label_fixes[k].at;
        int target = o.label_fixes[k].target;
        if (target < 0) {
            x86.putNumber(mut ref o.bytes, at, stub_at[-1 - target] - at - 4);
        } else {
            x86.putNumber(mut ref o.bytes, at, o.labels[target] - at - 4);
        }
    }
}

// Returns a complete executable file.
public List<byte> generateNative(ref syntax.Tree p, checker.Checker c, boolean linux) {
    mut emit.Native n = emit.Native {
        c: c, linux: linux, vars: [], owned: [], cells: [], constants: [], code: [], frame: 0, most: 0, labels: 0,
        body: 0, loop: 0, again: 0, after: 0, leave: 0, depth: 0, line: 0, quiet: true, current: -1,
        result: emit.noSpot(), units: [], unit_ids: Map {}, texts: Map {}, data: []
    };
    for (int type = 0; type < n.c.types.rows.length; type++) {      // so that `sizeOf` can look it up
        if (typing.caseCount(ref p, ref n.c.types, type) > 0) { emit.nativeBoxed(ref p, mut ref n, type); }
    }
    mut x86.Code o = x86.Code {
        linux: linux, bytes: [], units: [], unit_fixes: [], labels: [], label_fixes: [], stubs: [], registers: Map {},
        saved: [], saved_at: 0
    };
    int begin = emit.runtimeUnit(mut ref n, "$begin");
    int main = emit.unitFor(mut ref n, "start", 0, 0);
    mut List<int> stop_units = [];
    for (String name : ["$overflow", "$zeroDivide", "$badIndex", "$tooDeep"]) {
        add(mut ref stop_units, emit.runtimeUnit(mut ref n, ref name));
    }
    // The system starts here, with its own stack.
    x86.emitBytes(mut ref o, [72, 137, 224, 72, 131, 236, 64, 72, 137, 4, 36]);
    x86.callTo(mut ref o, begin);
    x86.emitBytes(mut ref o, [72, 137, 196, 72, 131, 236, 64]);
    x86.callTo(mut ref o, main);
    for (int unit = 0; unit < n.units.length; unit++) {         // more are added while this goes on
        units.nativeUnit(ref p, mut ref n, unit);
        while (o.units.length <= unit) { add(mut ref o.units, -1); }
        mut int line = 0;
        if (n.units[unit].kind == "function" && !n.quiet) { line = messages.codeLine(p.decls[n.units[unit].id].at); }
        assemble(ref n, mut ref o, unit, line, ref stop_units);
    }
    for (int k = 0; k < o.unit_fixes.length; k++) {
        int at = o.unit_fixes[k].at;
        x86.putNumber(mut ref o.bytes, at, o.units[o.unit_fixes[k].target] - at - 4);
    }
    if (linux) { return linuxFile(ref o.bytes, ref n.data); }
    return macFile(ref o.bytes, ref n.data);
}

// ---- Executable files ----
// Both have a page with headers, then the code, then the texts. The globals take no room in the file.

void addText(mut ref List<byte> out, ref String text, int size) {
    List<byte> bytes = toBytes(ref text);
    for (int i = 0; i < size; i++) {
        if (i < bytes.length) { add(mut ref out, bytes[i]); } else { add(mut ref out, 0); }
    }
}

void addNumbers(mut ref List<byte> out, ref List<long> values, int size) {
    for (long value : values) { x86.addNumber(mut ref out, value, size); }
}

List<byte> joinParts(List<byte> header, ref List<byte> code, ref List<byte> data) {
    mut List<byte> out = header;
    while (out.length < 4096) { add(mut ref out, 0); }
    for (byte b : code) { add(mut ref out, b); }
    while (out.length % 4096 != 0) { add(mut ref out, 0); }
    for (byte b : data) { add(mut ref out, b); }
    while (out.length % 4096 != 0) { add(mut ref out, 0); }
    return out;
}

void macSegment(mut ref List<byte> out, ref String name, long address, long size, long from, long file_size,
                int access) {
    addNumbers(mut ref out, [25, 72], 4);
    addText(mut ref out, ref name, 16);
    addNumbers(mut ref out, [address, size, from, file_size], 8);
    addNumbers(mut ref out, [access, access, 0, 0], 4);
}

List<byte> macFile(ref List<byte> code, ref List<byte> data) {
    int code_size = emit.roundUp(code.length + 4096, 4096);
    int data_size = emit.roundUp(data.length, 4096);
    mut List<byte> h = [];
    addNumbers(mut ref h, [4277009103, 16777223, 3, 2, 5, 4 * 72 + 184, 1, 0], 4);
    macSegment(mut ref h, "__PAGEZERO", 0, x86.codeBase(false), 0, 0, 0);
    macSegment(mut ref h, "__TEXT", x86.codeBase(false), code_size, 0, code_size, 5);
    macSegment(mut ref h, "__TEXTS", x86.dataBase(false), data_size, code_size, data_size, 1);
    macSegment(mut ref h, "__DATA", x86.globalBase(false), 4096, code_size + data_size, 0, 3);
    addNumbers(mut ref h, [5, 184, 4, 42], 4);              // the registers at the start: all 0 but rip
    for (int i = 0; i < 21; i++) {
        if (i == 16) {
            x86.addNumber(mut ref h, x86.codeBase(false) + 4096, 8); } else { x86.addNumber(mut ref h, 0, 8);
        }
    }
    return joinParts(h, ref code, ref data);
}

void linuxSegment(mut ref List<byte> out, int access, long from, long address, long file_size, long size) {
    addNumbers(mut ref out, [1, access], 4);
    addNumbers(mut ref out, [from, address, address, file_size, size, 4096], 8);
}

List<byte> linuxFile(ref List<byte> code, ref List<byte> data) {
    int code_size = emit.roundUp(code.length + 4096, 4096);
    int data_size = emit.roundUp(data.length, 4096);
    mut List<byte> h = [127, 69, 76, 70, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    addNumbers(mut ref h, [2, 62], 2);
    x86.addNumber(mut ref h, 1, 4);
    addNumbers(mut ref h, [x86.codeBase(true) + 4096, 64, 0], 8);
    x86.addNumber(mut ref h, 0, 4);
    addNumbers(mut ref h, [64, 56, 4, 64, 0, 0], 2);
    linuxSegment(mut ref h, 5, 0, x86.codeBase(true), code_size, code_size);
    linuxSegment(mut ref h, 4, code_size, x86.dataBase(true), data_size, data_size);
    linuxSegment(mut ref h, 6, 0, x86.globalBase(true), 0, 4096);
    addNumbers(mut ref h, [1685382481, 6], 4);              // the stack need not be executable
    addNumbers(mut ref h, [0, 0, 0, 0, 0, 16], 8);
    return joinParts(h, ref code, ref data);
}
