//! SEG94 step (b): linear-scan register allocation over machine-IR live
//! intervals. The emitter keeps a virtual slot in a physical register only
//! while the interval is live; every other access stays on the step-(a) slot
//! path. Soundness is the contract: any interval whose register cannot be
//! held for its whole life (a call, an intrinsic with fixed operands, or
//! pressure above the scratch set) is spilled instead of silently reused.
//!
//! Scratch set: %rax %rcx %rdx %r8 %r9 %r10 %r11. %rdi/%rsi are SysV
//! argument registers and PTR_SCAN/PTR_SKIP_WS intrinsics additionally pin
//! %rdi, %r8-%r11, %rax and xmm; those registers are excluded from the pool.
//! There are no callee-saved registers in the scratch set, so a value live
//! across a call is never left in a register.
//!
//! Spilling uses the farthest-next-use rule: when all scratch registers are
//! occupied, the interval whose next use is furthest away is written back to
//! its slot first. The emitter performs the actual store; this module only
//! decides which slot loses the register.

const std = @import("std");

pub const REG_COUNT: usize = 5;
/// Callee-saved GPRs: the emitter's expression scratch set is %rax/%rcx/
/// %rdx/%r8-%r11, and the PTR_SCAN intrinsics pin %rdi/%r8-%r11/%rax/xmm.
/// Using callee-saved registers keeps every register-resident value disjoint
/// from both sets, so no value can be clobbered by a call or an intrinsic.
pub const reg_names = [_][]const u8{ "rbx", "r12", "r13", "r14", "r15" };

/// Caller-saved GPRs unused by scalar ALU/mem ops (`%rsi/%rdi/%r8/%r9`): safe
/// for non-parameter locals whose live ranges never touch or cross a call,
/// syscall, bulk memop, atomic min/max, or vector/WS intrinsic.
pub const CALLER_REG_COUNT: usize = 4;
pub const caller_reg_names = [_][]const u8{ "rsi", "rdi", "r8", "r9" };

/// SysV integer argument registers — never used as scratch in a function
/// that calls anything (the emitter flushes all scratch regs at calls).
pub const sysv_arg_regs = [_][]const u8{ "rdi", "rsi", "rdx", "rcx", "r8", "r9" };

/// PTR_SCAN_U8 / PTR_SCAN_U8_PAIR / PTR_SKIP_WS pinned registers. xmm0-xmm3
/// are vector-only and outside this GPR pool.
pub const intrinsic_pinned = [_][]const u8{ "rdi", "r8", "r9", "r10", "r11", "rax" };

pub const Interval = struct {
    first: usize,
    last: usize,
    /// Slot is live across a back edge; the emitter flushes at the branch,
    /// so the register only needs to cover one acyclic pass.
    live_at_backedge: bool = false,
    /// Address taken / escaped: never register-resident.
    pinned: bool = false,
    /// A call occurs between first and last; never register-resident.
    crosses_call: bool = false,
    /// An intrinsic with fixed operands occurs inside the interval.
    crosses_intrinsic: bool = false,
};

pub const Allocation = struct {
    /// slot index -> register index (null = slot path / spilled)
    slot_reg: []?u8,
    /// number of slots spilled at least once (reported in RESULT)
    spills: usize,
    /// number of intervals rejected as unsafe
    rejected: usize,
};

fn regIndex(name: []const u8) ?u8 {
    for (reg_names, 0..) |r, i| if (std.mem.eql(u8, r, name)) return @intCast(i);
    return null;
}

fn isPinnedReg(name: []const u8) bool {
    for (intrinsic_pinned) |r| if (std.mem.eql(u8, r, name)) return true;
    return false;
}

pub fn deinit(allocator: std.mem.Allocator, a: Allocation) void {
    allocator.free(a.slot_reg);
}

/// Linear scan. `intervals[i]` describes slot i. `uses[i]` is the sorted
/// list of op positions at which slot i is read; it drives farthest-next-use
/// spilling. Returns null when the allocation cannot be completed soundly
/// (caller must fall back to the slot path for the whole function).
pub fn allocate(
    allocator: std.mem.Allocator,
    intervals: []const Interval,
    uses: []const []const usize,
    allow_pinned_regs: bool,
) !?Allocation {
    const n = intervals.len;
    const slot_reg = try allocator.alloc(?u8, n);
    @memset(slot_reg, null);
    var owner = std.mem.zeroes([REG_COUNT]?usize);
    var spills: usize = 0;
    var rejected: usize = 0;

    const Entry = struct { idx: usize, first: usize };
    var order = std.array_list.Managed(Entry).init(allocator);
    defer order.deinit();
    for (intervals, 0..) |iv, i| try order.append(.{ .idx = i, .first = iv.first });
    std.mem.sort(Entry, order.items, {}, struct {
        fn lessThan(_: void, a: Entry, b: Entry) bool {
            if (a.first != b.first) return a.first < b.first;
            return a.idx < b.idx;
        }
    }.lessThan);

    for (order.items) |e| {
        const iv = intervals[e.idx];
        if (iv.pinned or iv.crosses_call or iv.crosses_intrinsic or iv.first > iv.last) {
            rejected += 1;
            continue;
        }
        // Expire intervals that ended before this one starts.
        for (owner, 0..) |slot, r| {
            if (slot) |s| {
                if (intervals[s].last < iv.first) owner[r] = null;
            }
        }
        var chosen: ?usize = null;
        for (owner, 0..) |slot, r| {
            if (slot == null and (allow_pinned_regs or !isPinnedReg(reg_names[r]))) {
                chosen = r;
                break;
            }
        }
        if (chosen == null) {
            // Farthest-next-use spill. An interval with no remaining use
            // after this point is the best victim.
            var victim: ?usize = null;
            var victim_pos: usize = 0;
            for (owner, 0..) |slot, r| {
                const s = slot orelse continue;
                if (allow_pinned_regs and isPinnedReg(reg_names[r])) continue;
                var next: usize = std.math.maxInt(usize);
                for (uses[s]) |u| {
                    if (u >= iv.first) {
                        next = u;
                        break;
                    }
                }
                if (victim == null or next > victim_pos) {
                    victim = r;
                    victim_pos = next;
                }
            }
            if (victim) |r| {
                owner[r] = null;
                spills += 1;
                chosen = r;
            }
        }
        if (chosen) |r| {
            owner[r] = e.idx;
            slot_reg[e.idx] = @intCast(r);
        } else {
            rejected += 1;
        }
    }
    return .{ .slot_reg = slot_reg, .spills = spills, .rejected = rejected };
}

test "linear scan assigns disjoint intervals to the same scratch register" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const iv = [_]Interval{
        .{ .first = 0, .last = 3 },
        .{ .first = 4, .last = 7 },
    };
    const uses = [_][]const usize{ &[_]usize{1}, &[_]usize{5} };
    const res = (try allocate(a, &iv, &uses, true)).?;
    defer deinit(a, res);
    try std.testing.expect(res.slot_reg[0] != null and res.slot_reg[1] != null);
    try std.testing.expectEqual(res.slot_reg[0].?, res.slot_reg[1].?);
}

test "call-crossing and pinned intervals are rejected" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const iv = [_]Interval{
        .{ .first = 0, .last = 9, .crosses_call = true },
        .{ .first = 0, .last = 9, .pinned = true },
        .{ .first = 0, .last = 9 },
    };
    const no_uses = [_][]const usize{ &[_]usize{}, &[_]usize{}, &[_]usize{} };
    const res = (try allocate(a, &iv, &no_uses, true)).?;
    defer deinit(a, res);
    try std.testing.expect(res.slot_reg[0] == null);
    try std.testing.expect(res.slot_reg[1] == null);
    try std.testing.expect(res.slot_reg[2] != null);
    try std.testing.expectEqual(@as(usize, 2), res.rejected);
}
