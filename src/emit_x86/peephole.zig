//! Basic peephole layer for the x86-64 asm backend (CB 57 / asm-opt-basic).
//!
//! This is deliberately a *text* filter over the emitted GNU-as stream: the
//! backend emits one assembly line at a time through `std.Io.Writer`, so a
//! streaming line filter is the lowest-risk place to add block-local
//! rewrites.  It never touches the register allocator (there is none) and
//! never performs global data flow.
//!
//! Safety stance (semantic-zero-change is the acceptance gate):
//!   * only `mov` (flag-neutral) instructions are removed/rewritten;
//!   * 32-bit self-moves are NOT removed (`movl %eax, %eax` zero-extends);
//!   * reload elimination only keeps a value in `%rax` across `cmpq`/`testq`,
//!     every other instruction invalidates the fact conservatively;
//!   * jump threading is driven by a map built from *source* labels whose
//!     whole body is a single `jmp`, so targets stay inside one function.
//!
//! When disabled the caller bypasses this filter entirely, so the emitted
//! bytes are identical to the pre-change emitter.

const std = @import("std");

pub const Options = struct {
    /// Module-level ABI selection, not an optimizer pass. Hosted modules
    /// share the native allocator with Vec growth and host runtime releases.
    hosted_heap: bool = false,
    /// Opt-in local scalar CFG pilot; off in every existing mode.
    loop_frame_homes: bool = false,
    /// Independent exact indexed word-load pilot; not combined with loop homes.
    index_word_loads: bool = false,
    /// Independent exact, scalar checked-byte equality pilot; release default is off.
    checked_byte_equal: bool = false,
    enabled: bool = false,
    /// mov r,r / adjacent duplicate literal-or-register loads.
    redundant_mov: bool = true,
    /// store %reg,MEM immediately followed by load MEM,%reg -> forward.
    store_load: bool = true,
    /// jmp to the immediately following label; jmp->jmp threading.
    dead_jmp: bool = true,
    /// repeated load of the same memory operand while the value is still
    /// known to live in %rax and the slot was not written.
    reload: bool = true,
    /// Emit-time literal folding (consumed by emit_x86/mod.zig, not here).
    const_fold: bool = true,
    /// SEG70: apply slot reuse + dead-store + load forwarding inside the
    /// emitter's buffered per-function pass instead of this streaming filter.
    emitter_roundtrip: bool = false,
    /// SEG94 step (a): the CB 57 passes are on by default on the MIR-backed
    /// buffered path. The legacy `.{}` wrappers (byte-identical `off`) and
    /// the old roundtrip test tier leave this false; only the CLI default
    /// and `basic` set it.
    mir_basic_passes: bool = false,
    /// SEG105 Phase 3: lower `call *%r10` through a retpoline thunk. Off by
    /// default; illegal CLI spellings are rejected before reaching here.
    retpoline: bool = false,
    /// SEG105 Phase 3: emit `endbr64` at indirectly reachable function entries
    /// plus the IBT `.note.gnu.property`. Off by default.
    cet_endbr64: bool = false,
};

const vtable: std.Io.Writer.VTable = .{ .drain = Filter.drain };

/// Fixed-size scratch for a held line.  Lines longer than this simply skip
/// the cross-line rules and pass through unchanged; no allocation, no risk.
const line_cap = 1024;
const mem_cap = 128;

pub const Filter = struct {
    io_writer: std.Io.Writer,
    storage: [8192]u8 = std.mem.zeroes([8192]u8),
    sink: *std.Io.Writer,
    opts: Options,

    /// Partial (newline-free) tail of the incoming byte stream.
    partial: std.array_list.Managed(u8),

    /// One line of lookahead, copied into `held` so the caller's buffer can
    /// be reused after the pair has been decided. `held` is NOT emitted yet:
    /// its emission is decided when the following line arrives (or at finish).
    held: [line_cap]u8 = undefined,
    held_len: usize = 0,
    has_held: bool = false,
    /// Scratch for a rewritten lookahead line (store->load forwarding).
    rewrite: [line_cap]u8 = undefined,

    /// label -> final target, built from source-level single-jump labels.
    forwarding: std.StringHashMap([]const u8),

    /// Memory operand whose value is currently known to be in %rax.
    known_mem: [mem_cap]u8 = undefined,
    known_mem_len: usize = 0,

    pub fn init(allocator: std.mem.Allocator, sink: *std.Io.Writer, opts: Options) !Filter {
        var self = Filter{
            .io_writer = .{ .buffer = &.{}, .end = 0, .vtable = &vtable },
            .sink = sink,
            .opts = opts,
            .partial = std.array_list.Managed(u8).init(allocator),
            .forwarding = std.StringHashMap([]const u8).init(allocator),
        };
        // `init` returns by value: rebind the buffer to live storage.
        self.io_writer.buffer = &self.storage;
        return self;
    }

    pub fn deinit(self: *Filter) void {
        self.partial.deinit();
        self.forwarding.deinit();
    }

    pub fn writer(self: *Filter) *std.Io.Writer {
        self.io_writer.buffer = &self.storage;
        if (self.io_writer.end > self.storage.len) self.io_writer.end = 0;
        return &self.io_writer;
    }

    /// Push buffered bytes into the filter and flush the one-line lookahead.
    pub fn finish(self: *Filter) !void {
        // Rebind after `init` returned by value (the original storage pointer
        // would otherwise dangle).
        self.io_writer.buffer = &self.storage;
        if (self.io_writer.end > self.storage.len) self.io_writer.end = 0;
        try self.io_writer.flush();
        if (self.partial.items.len != 0) {
            try self.processLine(self.partial.items);
            self.partial.clearRetainingCapacity();
        }
        if (self.has_held) {
            try self.emitDecided(self.held[0..self.held_len]);
            self.has_held = false;
        }
    }

    fn drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        const self: *Filter = @fieldParentPtr("io_writer", w);
        if (w.end != 0) {
            self.consume(w.buffer[0..w.end]) catch return error.WriteFailed;
            w.end = 0;
        }
        var total: usize = 0;
        for (data, 0..) |slice, i| {
            const reps: usize = if (i + 1 == data.len) splat else 1;
            for (0..reps) |_| {
                self.consume(slice) catch return error.WriteFailed;
                total += slice.len;
            }
        }
        return total;
    }

    fn consume(self: *Filter, bytes: []const u8) !void {
        var start: usize = 0;
        for (bytes, 0..) |c, i| {
            if (c == '\n') {
                if (self.partial.items.len == 0) {
                    // SEG70: the common case is a whole line in this write.
                    // Process it in place instead of copying through `partial`.
                    try self.processLine(bytes[start .. i + 1]);
                } else {
                    try self.partial.appendSlice(bytes[start .. i + 1]);
                    try self.processLine(self.partial.items);
                    self.partial.clearRetainingCapacity();
                }
                start = i + 1;
            }
        }
        if (start < bytes.len) try self.partial.appendSlice(bytes[start..]);
    }

    fn hold(self: *Filter, line: []const u8) !void {
        if (line.len <= line_cap) {
            @memcpy(self.held[0..line.len], line);
            self.held_len = line.len;
            self.has_held = true;
        } else {
            // Long line: no lookahead possible, decide it immediately.
            try self.emitDecided(line);
        }
    }

    fn processLine(self: *Filter, line: []const u8) !void {
        if (!self.has_held) {
            try self.hold(line);
            return;
        }
        const prev = self.held[0..self.held_len];
        const next = try self.decidePrev(prev, line);
        self.has_held = false;
        self.held_len = 0;
        if (next) |n| try self.hold(n); // null means the lookahead was dropped
    }

    /// Decide the emission of `prev` now that `curr` is visible. Returns the
    /// line to keep as the next lookahead (possibly rewritten), or null when
    /// `curr` was folded away. `curr` itself is never emitted here.
    fn decidePrev(self: *Filter, prev: []const u8, curr: []const u8) !?[]const u8 {
        // (3) jmp to the immediately following label: fall-through is equal.
        if (self.opts.dead_jmp) {
            if (jmpTarget(prev)) |target| {
                if (isLabelLine(curr, target)) {
                    // Fall into the next label is equivalent: drop prev.
                    self.known_mem_len = 0;
                    return curr;
                }
            }
        }

        // (1) store %reg,MEM then load MEM,%reg with nothing in between.
        if (self.opts.store_load) {
            if (parseMovRegToMem(prev)) |st| {
                if (parseMovMemToReg(curr)) |ld| {
                    if (std.mem.eql(u8, st.mem, ld.mem)) {
                        try self.emitDecided(prev); // store stays
                        if (std.mem.eql(u8, st.reg, ld.reg)) return null; // drop load
                        // SEG70: parseMov* already returns registers WITH the
                        // leading '%' ("%r10"). The old "%%{s}" form emitted
                        // invalid `%%r10` operands and made this pass unusable
                        // on real drivers (assembler: bad register name).
                        const repl = std.fmt.bufPrint(&self.rewrite, "    movq {s}, {s}\n", .{ st.reg, ld.reg }) catch return curr;
                        return repl;
                    }
                }
            }
        }

        // (1) adjacent duplicate load into the same register from a literal
        // or a register. Memory duplicates are handled by the reload rule.
        if (self.opts.redundant_mov and std.mem.eql(u8, prev, curr) and dupSafeMov(curr)) {
            try self.emitDecided(prev);
            return null; // drop curr
        }

        try self.emitDecided(prev);
        return curr;
    }

    fn emitDecided(self: *Filter, line_in: []const u8) !void {
        var line = line_in;

        // (1) mov r,r self move. movl is excluded: it zero-extends rax.
        if (self.opts.redundant_mov and isSelfMov(line)) return;

        // (3) jmp -> jmp threading, limited to source-visible single-jump
        // labels in the same function.
        if (self.opts.dead_jmp) {
            if (jmpTarget(line)) |target| {
                if (self.forwarding.get(target)) |dest| {
                    var buf: [line_cap]u8 = undefined;
                    const repl = std.fmt.bufPrint(&buf, "    jmp {s}\n", .{dest}) catch "";
                    if (repl.len != 0) line = repl;
                }
            }
        }

        // (4) redundant stack-slot reload while the value is still in %rax.
        if (self.opts.reload) {
            if (parseMovMemToReg(line)) |ld| {
                if (std.mem.eql(u8, ld.reg, "rax")) {
                    if (self.known_mem_len != 0 and
                        std.mem.eql(u8, self.known_mem[0..self.known_mem_len], ld.mem))
                        return; // value already live in %rax
                    if (ld.mem.len <= mem_cap) {
                        @memcpy(self.known_mem[0..ld.mem.len], ld.mem);
                        self.known_mem_len = ld.mem.len;
                    } else self.known_mem_len = 0;
                    try self.sink.writeAll(line);
                    return;
                }
            }
            if (!preservesRaxAndMem(line)) self.known_mem_len = 0;
        }
        try self.sink.writeAll(line);
    }
};

fn trimmed(line: []const u8) []const u8 {
    return std.mem.trim(u8, line, " \t\n\r");
}

fn mnemonicAndArgs(line: []const u8, mnem: []const u8) ?[]const u8 {
    const t = std.mem.trimStart(u8, line, " \t");
    if (!std.mem.startsWith(u8, t, mnem)) return null;
    if (t.len == mnem.len) return "";
    if (t[mnem.len] != ' ' and t[mnem.len] != '\t') return null;
    return std.mem.trim(u8, t[mnem.len..], " \t\n");
}

/// Return the target of `    jmp NAME` (indirect jumps are ignored).
pub fn jmpTarget(line: []const u8) ?[]const u8 {
    const args = mnemonicAndArgs(line, "jmp") orelse return null;
    if (args.len == 0 or args[0] == '*' or args[0] == '%') return null;
    if (std.mem.indexOfAny(u8, args, " \t") != null) return null;
    return args;
}

pub fn isLabelLine(line: []const u8, name: []const u8) bool {
    const t = trimmed(line);
    if (t.len != name.len + 1 or t[t.len - 1] != ':') return false;
    return std.mem.eql(u8, t[0..name.len], name);
}

/// SEG70: exported so the emitter's buffered per-function pass can apply the
/// same block-local load/store rules without paying for the streaming writer.
pub const MovMemToReg = struct { mem: []const u8, reg: []const u8 };
pub const MovRegToMem = struct { reg: []const u8, mem: []const u8 };

pub fn parseMovMemToReg(line: []const u8) ?MovMemToReg {
    const args = mnemonicAndArgs(line, "movq") orelse return null;
    const comma = std.mem.indexOfScalar(u8, args, ',') orelse return null;
    const mem = std.mem.trim(u8, args[0..comma], " \t");
    const reg = std.mem.trim(u8, args[comma + 1 ..], " \t");
    if (mem.len == 0 or std.mem.indexOfScalar(u8, mem, '(') == null) return null;
    if (reg.len < 2 or reg[0] != '%') return null;
    return .{ .mem = mem, .reg = reg };
}

pub fn parseMovRegToMem(line: []const u8) ?MovRegToMem {
    const args = mnemonicAndArgs(line, "movq") orelse return null;
    const comma = std.mem.indexOfScalar(u8, args, ',') orelse return null;
    const reg = std.mem.trim(u8, args[0..comma], " \t");
    const mem = std.mem.trim(u8, args[comma + 1 ..], " \t");
    if (reg.len < 2 or reg[0] != '%') return null;
    if (mem.len == 0 or std.mem.indexOfScalar(u8, mem, '(') == null) return null;
    return .{ .reg = reg, .mem = mem };
}

fn isSelfMov(line: []const u8) bool {
    const t = std.mem.trimStart(u8, line, " \t");
    const sp = std.mem.indexOfAny(u8, t, " \t") orelse return false;
    const mnem = t[0..sp];
    if (!std.mem.startsWith(u8, mnem, "mov")) return false;
    // movl %eax, %eax clears the upper 32 bits; not a no-op.
    if (std.mem.eql(u8, mnem, "movl")) return false;
    const args = std.mem.trim(u8, t[sp..], " \t\n");
    const comma = std.mem.indexOfScalar(u8, args, ',') orelse return false;
    const src = std.mem.trim(u8, args[0..comma], " \t");
    const dst = std.mem.trim(u8, args[comma + 1 ..], " \t");
    return src.len > 1 and dst.len > 1 and src[0] == '%' and dst[0] == '%' and
        std.mem.eql(u8, src, dst);
}

/// True when a repeated move from an immediate or a register to a register
/// cannot observe a changed value (no memory read is involved).
fn dupSafeMov(line: []const u8) bool {
    const t = std.mem.trimStart(u8, line, " \t");
    if (!std.mem.startsWith(u8, t, "mov")) return false;
    const sp = std.mem.indexOfAny(u8, t, " \t") orelse return false;
    const args = std.mem.trim(u8, t[sp..], " \t\n");
    const comma = std.mem.indexOfScalar(u8, args, ',') orelse return false;
    const src = std.mem.trim(u8, args[0..comma], " \t");
    const dst = std.mem.trim(u8, args[comma + 1 ..], " \t");
    if (src.len == 0 or dst.len == 0 or dst[0] != '%') return false;
    return src[0] == '$' or src[0] == '%';
}

/// Only these instructions may appear between a load into %rax and its
/// redundant re-load without invalidating the tracked slot value. Both are
/// flag-setting but neither writes %rax nor memory.
pub fn preservesRaxAndMem(line: []const u8) bool {
    const t = std.mem.trimStart(u8, line, " \t");
    return std.mem.startsWith(u8, t, "cmpq ") or std.mem.startsWith(u8, t, "testq ");
}

test "store-load forward emits a single-percent register-to-register mov" {
    // parseMovRegToMem / parseMovMemToReg hand back operands that already
    // carry their '%' sigil. The rewrite must not add a second one, otherwise
    // GNU as rejects the resulting `movq %%rcx, %%rax` line.
    var sink: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer sink.deinit();
    var filter = try Filter.init(std.testing.allocator, &sink.writer, .{});
    defer filter.deinit();

    const w = filter.writer();
    try w.writeAll("    movq %rcx, -8(%rbp)\n");
    try w.writeAll("    movq -8(%rbp), %rax\n");
    try filter.finish();

    try std.testing.expectEqualStrings(
        "    movq %rcx, -8(%rbp)\n    movq %rcx, %rax\n",
        sink.writer.buffered(),
    );
}
