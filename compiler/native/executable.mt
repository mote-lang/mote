// Native code, part 4: whole functions, and the executable file around them.

import messages;
import syntax;
import typing;
import check/checker;
import native/emit;
import native/machine;
import native/x86;
import native/arm64;
import native/units;

// ---- Whole functions ----

// How many of the jumps, which are in order, start before `at`.
int jumpsBefore(ref List<int> starts, int at) {
    mut int low = 0;
    mut int high = starts.length;
    while (low < high) {
        int middle = (low + high) / 2;
        if (starts[middle] < at) { low = middle + 1; } else { high = middle; }
    }
    return low;
}

// Moves the fixes from number `first` on to where their bytes are now.
void moveFixes(mut ref List<machine.Fix> fixes, int first, ref List<int> starts, ref List<int> gone) {
    for (int k = first; k < fixes.length; k++) { fixes[k].at -= gone[jumpsBefore(ref starts, fixes[k].at)]; }
}

// Fills in the jumps of a function, which is the last one so far. A jump over less than 128 bytes needs only 2, and
// one to the next instruction is left out. That can bring others near enough, so it is tried until nothing changes.
// Every step makes all distances shorter or leaves them, so what was short enough once stays so.
void shorten(mut ref machine.Code o, ref List<int> stub_at, int first_unit_fix, int first_data_fix) {
    int count = o.label_fixes.length;
    if (count == 0) { return; }
    mut List<int> starts = [];
    mut List<int> full = [];                // the size of the long form
    mut List<int> sizes = [];
    for (ref machine.Fix f : o.label_fixes) {
        mut int size = 6;
        if (o.bytes[f.at - 1] == 233) { size = 5; }
        add(mut ref starts, f.at + 4 - size);
        add(mut ref full, size);
        add(mut ref sizes, size);
    }
    mut List<int> goals = [];
    mut List<int> passed = [];              // how many jumps start before the goal
    for (ref machine.Fix f : o.label_fixes) {
        mut int goal = 0;
        if (f.target < 0) { goal = stub_at[-1 - f.target]; } else { goal = o.labels[f.target]; }
        add(mut ref goals, goal);
        add(mut ref passed, jumpsBefore(ref starts, goal));
    }
    mut List<int> gone = [0];               // how many bytes the jumps before each one have lost
    for (int k = 0; k < count; k++) { add(mut ref gone, 0); }
    mut boolean again = true;
    while (again) {
        again = false;
        for (int k = 0; k < count; k++) {
            int distance = goals[k] - gone[passed[k]] - (starts[k] - gone[k] + sizes[k]);
            mut int size = sizes[k];
            if (distance >= -128 && distance < 128) { size = 2; }
            if (goals[k] > starts[k] && distance == 0) { size = 0; }
            if (size < sizes[k]) {
                sizes[k] = size;
                again = true;
            }
        }
        for (int k = 0; k < count; k++) { gone[k + 1] = gone[k] + full[k] - sizes[k]; }
    }
    mut int to = starts[0];
    mut int from = starts[0];
    for (int k = 0; k <= count; k++) {
        mut int until = o.bytes.length;
        if (k < count) { until = starts[k]; }
        while (from < until) {
            o.bytes[to] = o.bytes[from];
            to += 1;
            from += 1;
        }
        if (k < count) {
            int distance = goals[k] - gone[passed[k]] - (to + sizes[k]);
            if (sizes[k] == 2) {
                if (full[k] == 5) { o.bytes[to] = 235; } else { o.bytes[to] = toByte(o.bytes[from + 1] - 16); }
                o.bytes[to + 1] = toByte((distance + 256) % 256);
            }
            if (sizes[k] > 2) {
                for (int i = 0; i < sizes[k] - 4; i++) { o.bytes[to + i] = o.bytes[from + i]; }
                machine.putNumber(mut ref o.bytes, to + sizes[k] - 4, distance);
            }
            to += sizes[k];
            from += full[k];
        }
    }
    while (o.bytes.length > to) { removeLast(mut ref o.bytes); }
    moveFixes(mut ref o.unit_fixes, first_unit_fix, ref starts, ref gone);
    moveFixes(mut ref o.data_fixes, first_data_fix, ref starts, ref gone);
}

void growStack(mut ref machine.Code o, int by) {
    if (by > 0) { x86.withNumber(mut ref o, true, 129, 5, 4, by); }
}

void assemble(ref emit.Native n, mut ref machine.Code o, int unit, int too_deep, ref List<int> stop_units) {
    o.labels = [];
    for (int i = 0; i <= n.labels; i++) { add(mut ref o.labels, -1); }
    o.label_fixes = [];
    o.stubs = [];
    o.registers = Map {};
    o.saved = [];
    machine.chooseRegisters(ref n, mut ref o, [3, 12, 13, 14, 15]);
    mut int most_args = 0;
    for (ref emit.Ins i : n.code) {
        if (i.args.length > most_args && i.op != emit.Op.System) { most_args = i.args.length; }
    }
    o.saved_at = -n.most - 8;
    int size = emit.roundUp(n.most + 8 * o.saved.length + 8 * most_args, 16);
    o.units[unit] = o.bytes.length;
    int first_unit_fix = o.unit_fixes.length;
    int first_data_fix = o.data_fixes.length;
    x86.emitBytes(mut ref o, [85, 72, 137, 229]);
    if (!n.quiet) {
        x86.onMemory(mut ref o, 0, true, 141, 0, 4, -size);
        x86.addressOf(mut ref o, 1, -1);
        x86.onMemory(mut ref o, 0, true, 59, 0, 1, 0);
        x86.stopIf(mut ref o, 2, 3, too_deep, -1, -1);
    }
    if (x86.pushes(ref o)) {
        growStack(mut ref o, n.most);
        for (int reg : copy(ref o.saved)) { x86.pushOrPop(mut ref o, 80, reg); }
        growStack(mut ref o, size - n.most - 8 * o.saved.length);
    } else {
        growStack(mut ref o, size);
        for (int k = 0; k < o.saved.length; k++) { x86.storeTo(mut ref o, o.saved[k], 5, o.saved_at - 8 * k, 8); }
    }
    for (ref emit.Cell c : n.cells) {
        if (c.offset > 0 && has(ref o.registers, c.offset)) {
            x86.loadFrom(mut ref o, orElse(get(ref o.registers, c.offset), 0), 5, c.offset, c.width);
        }
    }
    for (ref emit.Ins i : n.code) { x86.oneOperation(ref n, mut ref o, ref i); }

    // The stubs, which push what the runtime needs to know and call it.
    List<machine.Stub> stubs = copy(ref o.stubs);
    mut List<int> stub_at = [];
    mut List<int> calls = [-1, -1, -1, -1, -1];     // the label of the call for each kind, which the later ones jump to
    for (ref machine.Stub s : stubs) {
        add(mut ref stub_at, o.bytes.length);
        if (s.kind == 2 || s.kind == 4) {
            x86.fetch(ref n, mut ref o, 2, s.b);
            x86.fetch(ref n, mut ref o, 0, s.a);
            x86.emitBytes(mut ref o, [82, 80]);
        }
        x86.one(mut ref o, 104);
        machine.addNumber(mut ref o.bytes, s.line, 4);
        if (calls[s.kind] < 0) {
            calls[s.kind] = machine.newLabel(mut ref o);
            machine.putLabel(mut ref o, calls[s.kind]);
            mut int stop_unit = o.shift_unit;
            if (s.kind < 4) { stop_unit = stop_units[s.kind]; }
            x86.callTo(mut ref o, stop_unit);
        } else {
            x86.jumpTo(mut ref o, -1, calls[s.kind]);
        }
    }
    shorten(mut ref o, ref stub_at, first_unit_fix, first_data_fix);
}

// Returns a complete executable file.
public List<byte> generateNative(ref syntax.Tree p, checker.Checker c, boolean linux, boolean arm) {
    mut emit.Native n = emit.Native {
        c: c, linux: linux, arm: arm, vars: [], owned: [], cells: [], constants: [], code: [], frame: 0, most: 0, labels: 0,
        body: 0, loop: 0, again: 0, after: 0, leave: 0, depth: 0, line: 0, quiet: true, current: -1,
        result: emit.noSpot(), units: [], unit_ids: Map {}, texts: Map {}, data: []
    };
    for (int type = 0; type < n.c.types.rows.length; type++) {      // so that `sizeOf` can look it up
        if (typing.caseCount(ref p, ref n.c.types, type) > 0) { emit.nativeBoxed(ref p, mut ref n, type); }
    }
    mut machine.Code o = machine.Code {
        linux: linux, arm: arm, bytes: [], units: [], unit_fixes: [], data_fixes: [], labels: [], label_fixes: [], stubs: [], registers: Map {},
        saved: [], saved_at: 0, frame: 0, far: false, shift_unit: 0, last_label: -1, copy_at: 0, fill_at: 0
    };
    int begin = emit.runtimeUnit(mut ref n, "$begin");
    int main = emit.unitFor(mut ref n, "start", 0, 0);
    mut List<int> stop_units = [];
    for (String name : ["$overflow", "$zeroDivide", "$badIndex", "$tooDeep"]) {
        add(mut ref stop_units, emit.runtimeUnit(mut ref n, ref name));
    }
    // The system starts here, with its own stack.
    if (arm) {
        arm64.begin(mut ref o, begin, main);
    } else {
        x86.emitBytes(mut ref o, [72, 137, 224, 72, 131, 236, 64, 72, 137, 4, 36]);
        x86.callTo(mut ref o, begin);
        x86.emitBytes(mut ref o, [72, 137, 196, 72, 131, 236, 64]);
        x86.callTo(mut ref o, main);
    }
    for (int unit = 0; unit < n.units.length; unit++) {         // more are added while this goes on
        units.nativeUnit(ref p, mut ref n, unit);
        while (o.units.length <= unit) { add(mut ref o.units, -1); }
        mut int line = 0;
        if (n.units[unit].kind == "function" && !n.quiet) { line = messages.codeLine(p.decls[n.units[unit].id].at); }
        if (arm) {
            arm64.assemble(ref n, mut ref o, unit, line, ref stop_units);
        } else {
            assemble(ref n, mut ref o, unit, line, ref stop_units);
        }
    }
    for (int k = 0; k < o.unit_fixes.length; k++) {
        int at = o.unit_fixes[k].at;
        int target = o.units[o.unit_fixes[k].target];
        if (!arm) {
            machine.putNumber(mut ref o.bytes, at, target - at - 4);
        } else if (arm64.isAddress(ref o.bytes, at)) {
            arm64.putTarget(mut ref o.bytes, at, machine.codeBase(true) + linuxHeader() + target);
        } else {
            arm64.putTarget(mut ref o.bytes, at, target);
        }
    }
    // On Linux the texts follow the code in the file, so they start somewhere inside a page. Each holds its own address.
    mut int inside = 0;
    if (linux) { inside = linuxCodeEnd(o.bytes.length) % linuxPage(arm); }
    for (ref String text : keys(ref n.texts)) {
        int at = orElse(get(ref n.texts, ref text), 0);
        if (linux) { machine.putNumber(mut ref n.data, at, machine.dataBase(linux) + inside + at + 16); }
    }
    for (int k = 0; k < o.data_fixes.length; k++) {
        int at = o.data_fixes[k].at;
        int target = o.data_fixes[k].target;
        mut long address = machine.dataBase(linux) + inside + target;
        if (target < 0) { address = machine.globalBase(linux) + 8 * toLong(-1 - target); }
        if (!linux) { address -= machine.codeBase(linux) + 4096 + at + 4; }
        if (arm) {
            arm64.putTarget(mut ref o.bytes, at, address);
        } else {
            machine.putNumber(mut ref o.bytes, at, address);
        }
    }
    if (linux) { return linuxFile(ref o.bytes, ref n.data, arm); }
    return macFile(ref o.bytes, ref n.data);
}

// ---- Executable files ----
// Both have headers, then the code, then the texts. The globals take no room in the file. On macOS each part starts
// at a new page. Linux can load parts that do not, so nothing is between them.

// Linux on ARM can have pages of up to 64 KB, and a part must start at the same place in its page as in the file.
int linuxPage(boolean arm) {
    if (arm) { return 65536; }
    return 4096;
}
int linuxHeader() { return 64 + 4 * 56; }
int linuxCodeEnd(int size) { return emit.roundUp(linuxHeader() + size, 8); }

void addText(mut ref List<byte> out, ref String text, int size) {
    List<byte> bytes = toBytes(ref text);
    for (int i = 0; i < size; i++) {
        if (i < bytes.length) { add(mut ref out, bytes[i]); } else { add(mut ref out, 0); }
    }
}

void addNumbers(mut ref List<byte> out, ref List<long> values, int size) {
    for (long value : values) { machine.addNumber(mut ref out, value, size); }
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
    macSegment(mut ref h, "__PAGEZERO", 0, machine.codeBase(false), 0, 0, 0);
    macSegment(mut ref h, "__TEXT", machine.codeBase(false), code_size, 0, code_size, 5);
    macSegment(mut ref h, "__TEXTS", machine.dataBase(false), data_size, code_size, data_size, 1);
    macSegment(mut ref h, "__DATA", machine.globalBase(false), 4096, code_size + data_size, 0, 3);
    addNumbers(mut ref h, [5, 184, 4, 42], 4);              // the registers at the start: all 0 but rip
    for (int i = 0; i < 21; i++) {
        if (i == 16) {
            machine.addNumber(mut ref h, machine.codeBase(false) + 4096, 8); } else { machine.addNumber(mut ref h, 0, 8);
        }
    }
    return joinParts(h, ref code, ref data);
}

void linuxSegment(mut ref List<byte> out, int access, long from, long address, long file_size, long size, int page) {
    addNumbers(mut ref out, [1, access], 4);
    addNumbers(mut ref out, [from, address, address, file_size, size, page], 8);
}

List<byte> linuxFile(ref List<byte> code, ref List<byte> data, boolean arm) {
    int page = linuxPage(arm);
    mut int processor = 62;
    if (arm) { processor = 183; }
    int code_size = linuxCodeEnd(code.length);
    int data_size = data.length;
    mut List<byte> h = [127, 69, 76, 70, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    addNumbers(mut ref h, [2, processor], 2);
    machine.addNumber(mut ref h, 1, 4);
    addNumbers(mut ref h, [machine.codeBase(true) + linuxHeader(), 64, 0], 8);
    machine.addNumber(mut ref h, 0, 4);
    addNumbers(mut ref h, [64, 56, 4, 64, 0, 0], 2);
    linuxSegment(mut ref h, 5, 0, machine.codeBase(true), code_size, code_size, page);
    linuxSegment(mut ref h, 4, code_size, machine.dataBase(true) + code_size % page, data_size, data_size, page);
    linuxSegment(mut ref h, 6, 0, machine.globalBase(true), 0, 4096, page);
    addNumbers(mut ref h, [1685382481, 6], 4);              // the stack need not be executable
    addNumbers(mut ref h, [0, 0, 0, 0, 0, 16], 8);
    for (byte b : code) { add(mut ref h, b); }
    while (h.length < code_size) { add(mut ref h, 0); }
    for (byte b : data) { add(mut ref h, b); }
    return h;
}
