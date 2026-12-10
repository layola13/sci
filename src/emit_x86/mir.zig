//! Segment 2 (SG ANALYSIS2): per-function machine IR for the x86 emitter.
//!
//! The emitter still consumes SA-IR text (macros, #def, @const already expanded
//! by `emitSourceInner`), but slot lifetime is no longer answered by ad-hoc
//! re-parsing: `Mir` lowers the active body lines into ops with explicit
//! virtual-slot defs/uses and a CFG, then runs a back-edge-aware iterative
//! liveness fixpoint. In the identity step the existing source-order
//! `reuseSlots` stays byte-for-byte in charge of assignment; Step 2 switches
//! assignment to the intervals computed here.
//!
//! Soundness stance (SEG86 lesson): CFG edges include backward edges, and a
//! slot live-out of a back-edge source keeps that source point in its live
//! interval. A value read again after the loop header re-executes therefore
//! cannot be recycled into a loop-body temporary. `ignore_back_edges` is a
//! test-only knob that builds a deliberately unsound variant.
//!
//! Conservative stance: a token that cannot be proved to be a def is a use;
//! an unresolved branch target gets edges to every block; ownership markers
//! the emitter drops are dropped here too. Over-approximating liveness can
//! only lose reuse, never create unsound reuse.

const std = @import("std");

pub const Options = struct {
    /// Deliberately unsound variant used only by regression tests.
    ignore_back_edges: bool = false,
};

pub const SlotInput = struct {
    name: []const u8,
    size: i64 = 8,
    pinned: bool = false,
};

pub const Kind = enum { label, jump, branch, intrinsic, op, meta };

pub const Op = struct {
    pos: usize,
    kind: Kind,
    block: usize,
    defs: []usize,
    uses: []usize,
    targets: [][]const u8,
};

pub const Block = struct {
    start: usize,
    end: usize,
    succs: []usize,
};

pub const Interval = struct {
    /// Inclusive op positions where the slot is live-before or live-after.
    /// Empty when first > last.
    first: usize,
    last: usize,
    /// Live-out of a back-edge source: the value must survive re-execution of
    /// the loop header.
    live_at_backedge: bool,
};

pub const Mir = struct {
    allocator: std.mem.Allocator,
    slots: []const []const u8,
    slot_sizes: []const i64,
    slot_pinned: []const bool,
    ops: []Op,
    blocks: []Block,
    intervals: []Interval,
    live_in: []u64,
    live_out: []u64,
    /// Per-op (live-before | live-after) bits, used for exact disjoint-live-set
    /// slot sharing (stricter than interval overlap, still sound).
    op_live: []u64,
    words_per_block: usize,
    back_edges: usize,

    pub fn getBit(bits: []const u64, slot: usize) bool {
        return (bits[slot / 64] & (@as(u64, 1) << @intCast(slot % 64))) != 0;
    }

    fn setBit(bits: []u64, slot: usize) void {
        bits[slot / 64] |= @as(u64, 1) << @intCast(slot % 64);
    }

    fn clearBit(bits: []u64, slot: usize) void {
        bits[slot / 64] &= ~(@as(u64, 1) << @intCast(slot % 64));
    }

    /// True when two virtual slots may share one physical frame offset:
    /// same size class, neither escaped, disjoint precise live intervals.
    /// Back edges are already folded into the intervals.
    pub fn mayShare(self: *const Mir, a: usize, b: usize) bool {
        if (a == b) return false;
        if (self.slot_pinned[a] or self.slot_pinned[b]) return false;
        if (self.slot_sizes[a] != self.slot_sizes[b]) return false;
        const ia = self.intervals[a];
        const ib = self.intervals[b];
        if (ia.first > ia.last or ib.first > ib.last) return true;
        return ia.last < ib.first or ib.last < ia.first;
    }

    /// Slots never live at any op are provably unread; Step 2 may drop their
    /// store traffic, but only where no address alias exists (pinned check).
    /// Exact rule: two slots may share iff they are never live at the same
    /// op. Back edges are folded into the per-op sets by the fixpoint.
    pub fn liveSetsDisjoint(self: *const Mir, a: usize, b: usize) bool {
        if (a == b or self.slot_pinned[a] or self.slot_pinned[b]) return false;
        if (self.slot_sizes[a] != self.slot_sizes[b]) return false;
        for (0..self.ops.len) |i| {
            const w = self.words_per_block;
            const base = i * w;
            if (getBit(self.op_live[base..], a) and getBit(self.op_live[base..], b)) return false;
        }
        return true;
    }

    /// Conservative register interference check: two slots may share a register
    /// only if they are never co-live and neither is written at an op where
    /// the other is live or written (safe with dead defs and back-edges).
    pub fn regSetsDisjoint(self: *const Mir, a: usize, b: usize) bool {
        if (a == b or self.slot_pinned[a] or self.slot_pinned[b]) return false;
        if (self.slot_sizes[a] != self.slot_sizes[b]) return false;
        for (self.ops, 0..) |op, i| {
            const w = self.words_per_block;
            const base = i * w;
            var a_busy = getBit(self.op_live[base..], a);
            if (!a_busy) {
                for (op.defs) |d| {
                    if (d == a) {
                        a_busy = true;
                        break;
                    }
                }
            }
            if (!a_busy) continue;
            var b_busy = getBit(self.op_live[base..], b);
            if (!b_busy) {
                for (op.defs) |d| {
                    if (d == b) {
                        b_busy = true;
                        break;
                    }
                }
            }
            if (b_busy) return false;
        }
        return true;
    }

    pub fn isNeverRead(self: *const Mir, slot: usize) bool {
        return self.intervals[slot].first == std.math.maxInt(usize);
    }

    pub fn deinit(self: *Mir) void {
        self.allocator.free(self.slots);
        self.allocator.free(self.slot_sizes);
        self.allocator.free(self.slot_pinned);
        for (self.ops) |op| {
            self.allocator.free(op.defs);
            self.allocator.free(op.uses);
            self.allocator.free(op.targets);
        }
        self.allocator.free(self.ops);
        for (self.blocks) |b| self.allocator.free(b.succs);
        self.allocator.free(self.blocks);
        self.allocator.free(self.intervals);
        self.allocator.free(self.live_in);
        self.allocator.free(self.live_out);
        self.allocator.free(self.op_live);
    }
};

fn identChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '%' or c == '$';
}

fn plainName(name_in: []const u8) []const u8 {
    var name = std.mem.trim(u8, name_in, " \t");
    if (name.len > 0 and (name[0] == '@' or name[0] == '%' or name[0] == '*' or name[0] == '^')) name = name[1..];
    return name;
}

/// Variant of mod.zig `parseOperand` name extraction: `p+16` names slot `p`,
/// `^p`/`*p` are bit-copies, `%r` and `@f` are not frame slots.
fn operandSlot(text_in: []const u8) ?[]const u8 {
    var text = std.mem.trim(u8, text_in, " \t");
    if (text.len > 1 and (text[0] == '^' or text[0] == '*')) text = std.mem.trim(u8, text[1..], " \t");
    if (text.len == 0 or text[0] == '@' or text[0] == '#') return null;
    if (std.mem.indexOfScalar(u8, text, '+')) |plus| text = std.mem.trim(u8, text[0..plus], " \t");
    if (std.mem.indexOfAny(u8, text, " \t")) |sp| text = text[0..sp];
    const name = plainName(text);
    return if (name.len != 0) name else null;
}

fn addUses(mir_slots: *const std.StringHashMap(usize), text: []const u8, uses: *std.array_list.Managed(usize)) !void {
    var i: usize = 0;
    while (i < text.len) {
        if (!identChar(text[i])) {
            i += 1;
            continue;
        }
        const start = i;
        i += 1;
        while (i < text.len and identChar(text[i])) i += 1;
        const tok = text[start..i];
        if (start > 0 and (text[start - 1] == '@' or text[start - 1] == '#')) continue;
        if (mir_slots.get(tok)) |idx| try uses.append(idx);
    }
}

fn addSlotUse(mir_slots: *const std.StringHashMap(usize), tok: []const u8, uses: *std.array_list.Managed(usize)) !void {
    if (operandSlot(tok)) |name| {
        if (mir_slots.get(name)) |idx| try uses.append(idx);
    }
}

fn uniqueAppend(list: *std.array_list.Managed(usize), v: usize) !void {
    for (list.items) |x| if (x == v) return;
    try list.append(v);
}

/// Classify one active body line. `defs`/`uses` are slot indices; `targets`
/// are source labels. A token that is not provably a def becomes a use.
fn classifyLine(
    line: []const u8,
    mir_slots: *const std.StringHashMap(usize),
    defs: *std.array_list.Managed(usize),
    uses: *std.array_list.Managed(usize),
    targets: *std.array_list.Managed([]const u8),
) !Kind {
    defs.clearRetainingCapacity();
    uses.clearRetainingCapacity();
    targets.clearRetainingCapacity();
    if (line.len > 1 and line[line.len - 1] == ':') {
        const name = std.mem.trim(u8, line[0 .. line.len - 1], " \t");
        if (name.len != 0) try targets.append(name);
        return .label;
    }
    if (line[0] == '!' or line[0] == '^' or line[0] == '[' or line[0] == '#') return .meta;

    if (std.mem.startsWith(u8, line, "br") and (line.len == 2 or line[2] == ' ' or line[2] == '\t')) {
        const arrow = std.mem.indexOf(u8, line, "->") orelse line.len;
        try addUses(mir_slots, line[0..arrow], uses);
        if (arrow < line.len) {
            var it = std.mem.splitScalar(u8, line[arrow + 2 ..], ',');
            while (it.next()) |part| {
                const name = std.mem.trim(u8, part, " \t");
                if (name.len != 0) try targets.append(name);
            }
        }
        return .branch;
    }
    if (std.mem.startsWith(u8, line, "jmp")) {
        var it = std.mem.splitScalar(u8, line[3..], ',');
        while (it.next()) |part| {
            const name = std.mem.trim(u8, part, " \t");
            if (name.len != 0) try targets.append(name);
        }
        return .jump;
    }
    if (std.mem.startsWith(u8, line, "EXPAND ")) {
        const rest = std.mem.trimStart(u8, line["EXPAND ".len..], " \t");
        const comma = std.mem.indexOfScalar(u8, rest, ',') orelse rest.len;
        const head = std.mem.trim(u8, rest[0..comma], " \t");
        // `EXPAND PTR_WRITE_U64 p, v`: macro word, then the written slot
        // (same convention as the emitter's collectVarNames).
        if (std.mem.indexOfAny(u8, head, " \t")) |_| {
            var j: usize = 0;
            while (j < head.len and head[j] != ' ' and head[j] != '\t') j += 1;
            while (j < head.len and (head[j] == ' ' or head[j] == '\t')) j += 1;
            const k = j;
            while (j < head.len and identChar(head[j])) j += 1;
            if (j > k) {
                if (operandSlot(head[k..j])) |name| {
                    if (mir_slots.get(name)) |idx| try uniqueAppend(defs, idx);
                }
            }
        }
        if (comma < rest.len) try addUses(mir_slots, rest[comma + 1 ..], uses);
        // The written operand is also conservatively read by the intrinsic.
        try addUses(mir_slots, head, uses);
        return .intrinsic;
    }
    if (std.mem.indexOfScalar(u8, line, '=')) |eq| {
        var dsts = std.mem.splitScalar(u8, line[0..eq], ',');
        while (dsts.next()) |part| {
            if (operandSlot(part)) |name| {
                if (mir_slots.get(name)) |idx| try uniqueAppend(defs, idx);
            }
        }
        try addUses(mir_slots, line[eq + 1 ..], uses);
        return .op;
    }
    if (std.mem.startsWith(u8, line, "store ")) {
        const rest = std.mem.trimStart(u8, line["store ".len..], " \t");
        var parts = std.mem.splitScalar(u8, rest, ',');
        while (parts.next()) |part| try addSlotUse(mir_slots, part, uses);
        return .op;
    }
    try addUses(mir_slots, line, uses);
    return .op;
}

fn allocBits(allocator: std.mem.Allocator, n: usize) ![]u64 {
    const bits = try allocator.alloc(u64, n);
    @memset(bits, 0);
    return bits;
}

/// Build MIR from comment-stripped body lines. Slots come from the emitter's
/// `Func.var_offsets`, so mir.zig never imports mod.zig (no cycle).
pub fn build(allocator: std.mem.Allocator, body: []const []const u8, slot_inputs: []const SlotInput, opts: Options) !Mir {
    var names = std.array_list.Managed([]const u8).init(allocator);
    var sizes = std.array_list.Managed(i64).init(allocator);
    var pinned_flags = std.array_list.Managed(bool).init(allocator);
    var slots = std.StringHashMap(usize).init(allocator);
    for (slot_inputs, 0..) |s, i| {
        try names.append(s.name);
        try sizes.append(s.size);
        try pinned_flags.append(s.pinned);
        try slots.put(s.name, i);
    }

    // Address-taken detection, identical to reuseSlots' `&v` / `&mut v` scan.
    for (body) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        var k: usize = 0;
        while (k < line.len) : (k += 1) {
            if (line[k] != '&') continue;
            var j = k + 1;
            while (j < line.len and (line[j] == ' ' or line[j] == '\t')) j += 1;
            if (j + 4 <= line.len and std.mem.startsWith(u8, line[j..], "mut ")) j += 4;
            const start = j;
            while (j < line.len and identChar(line[j])) j += 1;
            if (j > start) {
                if (slots.get(line[start..j])) |idx| pinned_flags.items[idx] = true;
            }
        }
    }

    const nslots = names.items.len;
    const wpb: usize = @max(1, (nslots + 63) / 64);

    var ops = std.array_list.Managed(Op).init(allocator);
    var labels = std.StringHashMap(usize).init(allocator);
    var block_start = std.array_list.Managed(usize).init(allocator);
    var block_end = std.array_list.Managed(usize).init(allocator);
    var cur_block: ?usize = null;

    var defs = std.array_list.Managed(usize).init(allocator);
    var uses = std.array_list.Managed(usize).init(allocator);
    var targets = std.array_list.Managed([]const u8).init(allocator);

    for (body, 0..) |raw, pos| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0) continue;
        const kind = try classifyLine(line, &slots, &defs, &uses, &targets);
        if (kind == .meta) continue;
        const dup_defs = try allocator.dupe(usize, defs.items);
        const dup_uses = try allocator.dupe(usize, uses.items);
        const dup_targets = try allocator.dupe([]const u8, targets.items);
        if (kind == .label) {
            const b = block_end.items.len;
            try block_start.append(ops.items.len);
            try block_end.append(ops.items.len);
            if (targets.items.len != 0) try labels.put(targets.items[0], b);
            cur_block = b;
        } else {
            if (cur_block == null) {
                const b = block_end.items.len;
                try block_start.append(ops.items.len);
                try block_end.append(ops.items.len);
                cur_block = b;
            }
            block_end.items[cur_block.?] = ops.items.len + 1;
        }
        try ops.append(.{
            .pos = pos,
            .kind = kind,
            .block = cur_block.?,
            .defs = dup_defs,
            .uses = dup_uses,
            .targets = dup_targets,
        });
    }

    const nblocks = block_end.items.len;
    var succs = try allocator.alloc([]usize, nblocks);
    for (succs) |*s| s.* = &[_]usize{};

    var back_edge_count: usize = 0;
    for (0..nblocks) |b| {
        const st = block_start.items[b];
        const en = block_end.items[b];
        if (st == en) continue;
        const last = ops.items[en - 1];
        var sl = std.array_list.Managed(usize).init(allocator);
        switch (last.kind) {
            .jump, .branch => {
                for (last.targets) |t| {
                    if (labels.get(t)) |dst| {
                        if (dst < b) back_edge_count += 1;
                        if (!(opts.ignore_back_edges and dst < b)) try uniqueAppend(&sl, dst);
                    } else {
                        for (0..nblocks) |d| try uniqueAppend(&sl, d);
                    }
                }
            },
            else => {
                if (b + 1 < nblocks) try uniqueAppend(&sl, b + 1);
            },
        }
        succs[b] = try sl.toOwnedSlice();
    }
    const effective_back_edges: usize = if (opts.ignore_back_edges) 0 else back_edge_count;

    var live_in = try allocBits(allocator, nblocks * wpb);
    var live_out = try allocBits(allocator, nblocks * wpb);
    var scratch_in = try allocBits(allocator, nblocks * wpb);
    var scratch_out = try allocBits(allocator, nblocks * wpb);
    var changed = true;
    var rounds: usize = 0;
    while (changed) : (rounds += 1) {
        changed = false;
        var b = nblocks;
        while (b > 0) {
            b -= 1;
            @memset(scratch_out[b * wpb .. (b + 1) * wpb], 0);
            for (succs[b]) |s| {
                for (0..wpb) |w| scratch_out[b * wpb + w] |= live_in[s * wpb + w];
            }
            // Op-level transfer (not the coarser uses/defs-per-block form):
            // walk the block backwards so a def that dominates its own use
            // inside the block does not make the value live at block entry.
            @memcpy(scratch_in[b * wpb .. (b + 1) * wpb], scratch_out[b * wpb .. (b + 1) * wpb]);
            var i = block_end.items[b];
            while (i > block_start.items[b]) {
                i -= 1;
                const op = ops.items[i];
                for (op.defs) |d| Mir.clearBit(scratch_in[b * wpb ..], d);
                for (op.uses) |u| Mir.setBit(scratch_in[b * wpb ..], u);
            }
            for (0..wpb) |w| {
                if (scratch_in[b * wpb + w] != live_in[b * wpb + w] or
                    scratch_out[b * wpb + w] != live_out[b * wpb + w]) changed = true;
            }
            @memcpy(live_in[b * wpb .. (b + 1) * wpb], scratch_in[b * wpb .. (b + 1) * wpb]);
            @memcpy(live_out[b * wpb .. (b + 1) * wpb], scratch_out[b * wpb .. (b + 1) * wpb]);
        }
        if (rounds > nblocks + 2) return error.LivenessDidNotConverge;
    }

    var intervals = try allocator.alloc(Interval, nslots);
    for (intervals) |*iv| iv.* = .{ .first = std.math.maxInt(usize), .last = 0, .live_at_backedge = false };
    const cur = try allocBits(allocator, wpb);
    const after_bits = try allocBits(allocator, wpb);
    const before_bits = try allocBits(allocator, wpb);
    const op_live = try allocBits(allocator, ops.items.len * wpb);
    for (0..nblocks) |b| {
        const st = block_start.items[b];
        const en = block_end.items[b];
        @memcpy(cur, live_out[b * wpb .. (b + 1) * wpb]);
        var i = en;
        while (i > st) {
            i -= 1;
            const op = ops.items[i];
            // `after_bits` is the live set on exit from this op (the live-in
            // of the following op); `before_bits` is that set after applying
            // this op's defs and uses.
            @memcpy(after_bits, cur);
            @memcpy(before_bits, cur);
            for (op.defs) |d| Mir.clearBit(before_bits, d);
            for (op.uses) |u| Mir.setBit(before_bits, u);
            @memcpy(cur, before_bits);
            for (0..wpb) |w| op_live[i * wpb + w] = before_bits[w] | after_bits[w];
            const is_back_src = (op.kind == .jump or op.kind == .branch) and i == en - 1 and
                blk: {
                for (succs[b]) |s| {
                    if (s < b) break :blk true;
                }
                break :blk false;
            };
            for (0..nslots) |s| {
                const live_after = Mir.getBit(after_bits, s);
                const live_before = Mir.getBit(before_bits, s);
                if (!live_before and !live_after) continue;
                intervals[s].first = @min(intervals[s].first, op.pos);
                intervals[s].last = @max(intervals[s].last, op.pos);
                if (is_back_src and live_after) intervals[s].live_at_backedge = true;
            }
        }
    }

    const blocks = try allocator.alloc(Block, nblocks);
    for (blocks, 0..) |*blk, i| blk.* = .{ .start = block_start.items[i], .end = block_end.items[i], .succs = succs[i] };

    return .{
        .allocator = allocator,
        .slots = try names.toOwnedSlice(),
        .slot_sizes = try sizes.toOwnedSlice(),
        .slot_pinned = try pinned_flags.toOwnedSlice(),
        .ops = try ops.toOwnedSlice(),
        .blocks = blocks,
        .intervals = intervals,
        .live_in = live_in,
        .live_out = live_out,
        .op_live = op_live,
        .words_per_block = wpb,
        .back_edges = effective_back_edges,
    };
}

const fixture = [_][]const u8{
    "L_ENTRY:",
    "    n = add 0, 100",
    "    jmp L_HEAD",
    "L_HEAD:",
    "    i = load 0 as i64",
    "    more = slt i, n",
    "    br more -> L_BODY, L_END",
    "L_BODY:",
    "    t = mul i, 3",
    "    s = load 1 as i64",
    "    s2 = add s, t",
    "    store 1, s2 as i64",
    "    jmp L_HEAD",
    "L_END:",
    "    return 0",
};
const fixture_slots = [_]SlotInput{
    .{ .name = "n" },
    .{ .name = "i" },
    .{ .name = "more" },
    .{ .name = "t" },
    .{ .name = "s" },
    .{ .name = "s2" },
};

fn slotIdx(m: *const Mir, name: []const u8) usize {
    for (m.slots, 0..) |s, i| if (std.mem.eql(u8, s, name)) return i;
    unreachable;
}

// SEG86 regression, machine-IR form: with the back edge present `n` is read
// in `L_END` after the loop header re-executes, so its precise interval
// covers the back-edge source and cannot be donated to the loop temp `t`.
test "precise liveness is back-edge aware" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var sound = try build(a, &fixture, &fixture_slots, .{});
    try std.testing.expect(sound.back_edges == 1);
    const n = slotIdx(&sound, "n");
    const t = slotIdx(&sound, "t");
    try std.testing.expect(sound.intervals[n].live_at_backedge);
    try std.testing.expect(!sound.mayShare(n, t));
}

// Deliberately unsound variant (back edges dropped) must be REJECTED by the
// same check: this is the regression corpus case for the SEG86 lesson.
test "unsound variant without back edges is rejected" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var sound = try build(a, &fixture, &fixture_slots, .{});
    var unsound = try build(a, &fixture, &fixture_slots, .{ .ignore_back_edges = true });
    try std.testing.expect(unsound.back_edges == 0);

    const n = slotIdx(&sound, "n");
    const t = slotIdx(&sound, "t");
    // The unsound analysis believes the slots can share...
    try std.testing.expect(unsound.mayShare(n, t));
    // ...but the sound analysis (the one the emitter uses) rejects it.
    try std.testing.expect(!sound.mayShare(n, t));
    try std.testing.expect(sound.intervals[n].live_at_backedge);
    try std.testing.expect(!unsound.intervals[n].live_at_backedge);
}

test "a later dead write still interferes with a live frame slot" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const body = [_][]const u8{
        "L_ENTRY:",
        "scratch = add 0, 6",
        "call @observe(scratch)",
        "saved = call @compute()",
        "scratch = add 0, 9",
        "return saved",
    };
    const slots = [_]SlotInput{ .{ .name = "scratch" }, .{ .name = "saved" } };
    var m = try build(arena.allocator(), &body, &slots, .{});
    const scratch = slotIdx(&m, "scratch");
    const saved = slotIdx(&m, "saved");
    try std.testing.expect(m.liveSetsDisjoint(scratch, saved));
    try std.testing.expect(!m.regSetsDisjoint(scratch, saved));
}
