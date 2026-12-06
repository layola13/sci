const std = @import("std");
const encoder = @import("encoder.zig");
const peephole = @import("peephole.zig");
const mir = @import("mir.zig");
const lsra = @import("lsra.zig");

pub const Buffer = encoder.Buffer;

/// CB 57 / asm-opt-basic. The asm backend emits one function at a time on a
/// single thread (build-asm has no parallel emission), so the active pass set
/// lives here for the emitter helpers. `emitSourceWithOpts` resets it on every
/// entry; the legacy wrappers always pass `.{}` (all passes off).
threadlocal var opt_config: peephole.Options = .{};

/// SEG91 step 2 master switch. Step 1's byte-identical assignment is
/// preserved in commit a65c67f5; setting this to false re-enables it here.
pub var use_precise_slot_assignment: bool = true;

/// SEG94: number of functions that fell back from precise MIR slot sharing
/// to the sound legacy frame. Pre-existing seg-92 liveness is unsound on
/// CFGs with back edges (canonical JSON checksums become 0 on the asm
/// route), so those functions stay on the legacy assignment.
pub var precise_fallback_count: usize = 0;
/// SEG94 step (b): number of functions that fell back from linear-scan RA
/// to the step-(a) slot path.
pub var lsra_fallback_count: usize = 0;
/// SEG94 step (b) master switch. A function that cannot be allocated
/// soundly keeps the step-(a) slot path; this flag only gates eligibility.
pub var use_linear_scan_ra: bool = true;
/// Set from `emit_start`: unit-test fixtures are library-mode emissions and
/// stay on the step-(a) slot path so their slot-reuse assertions remain valid.
var ra_emission_allowed: bool = true;
/// Only the marker-emission pass sets this; the step-(a) text stays clean.
var ra_emit_markers: bool = false;

const Operand = union(enum) {
    imm: i64,
    float: f64,
    variable: []const u8,
    slot: struct { name: []const u8, off: i64 },
    addr: []const u8,
};

const Func = struct {
    name: []const u8,
    /// `@export <name>` — this label must be visible to other link units.
    exported: bool = false,
    fallible: bool = false,
    rmw_seq: usize = 0,
    ui_seq: usize = 0,
    mmv_seq: usize = 0,
    /// SEG-78: distinct label stem per lowered PTR_SCAN_U8 call site.
    scan_seq: usize = 0,
    /// SEG-79: distinct label stem per lowered PTR_SKIP_WS call site.
    skip_seq: usize = 0,
    params: std.array_list.Managed([]const u8),
    body: std.array_list.Managed([]const u8),
    var_offsets: std.StringHashMap(i64),
    heap_vars: std.StringHashMap(void),
    /// Fixed-size `tmp = stack_alloc <size>` slots: the variable IS the frame
    /// address, so a bare use must lea the slot, not load its contents.
    stack_vars: std.StringHashMap(void),
    /// `tmp = stack_alloc <runtime expr>` variables whose frame size is not
    /// known until run time (e.g. sa_std/core/slice/sort.sa:7 `elem_size`).
    dyn_stack: std.StringHashMap([]const u8),
    var_width: std.StringHashMap([]const u8),
    /// SEG70: reservation size of each var, needed to keep slot reuse
    /// size-compatible (stack_alloc arrays are never shared with scalars).
    var_sizes: std.StringHashMap(i64),
    /// SEG70: true when a var is written but never read; only then can the
    /// buffered pass have a dead frame slot to drop.
    has_write_only: bool = false,
    next_offset: i64,
    /// SEG91: per-function machine IR + CFG-aware liveness. Built under the
    /// current emitter; in the identity step it is a shadow analysis only.
    mir: ?mir.Mir = null,
    /// SEG91: original (pre-reuse) offsets, so the precise assignment starts
    /// from distinct slots instead of the legacy pass's collapsed offsets.
    orig_offsets: std.StringHashMap(i64),
    /// SEG94 step (b): slot index -> callee-saved register index.
    ra_regs: ?[]?u8 = null,
    ra_owner: [lsra.REG_COUNT]?usize = std.mem.zeroes([lsra.REG_COUNT]?usize),
    ra_dirty: [lsra.REG_COUNT]bool = std.mem.zeroes([lsra.REG_COUNT]bool),
    ra_active: bool = false,

    fn slotOffset(self: *Func, name: []const u8) i64 {
        return self.var_offsets.get(name) orelse 0;
    }

    fn reserve(self: *Func, name: []const u8, size: i64) !i64 {
        if (self.var_offsets.get(name)) |off| return off;
        // Return the low address of the allocation: positive slot+off offsets
        // (stack arrays) must stay inside the frame, below %rbp.
        self.next_offset -= std.mem.alignForward(i64, size, 8);
        try self.var_offsets.put(name, self.next_offset);
        try self.var_sizes.put(name, size);
        return self.next_offset;
    }
};

fn firstWord(text: []const u8) []const u8 {
    if (std.mem.indexOfScalar(u8, text, ' ')) |i| return text[0..i];
    return text;
}

fn isIdentChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '%' or c == '$';
}

fn stripComment(raw: []const u8) []const u8 {
    const line = std.mem.trim(u8, raw, " \t\r");
    // `//` inside a string literal is data, not a comment: real corpora use
    // utf8:"http://host/path" and utf8:"foo//./bar" (rosetta 301, std_path).
    var i: usize = 0;
    var quoted = false;
    while (i < line.len) {
        const c = line[i];
        if (quoted) {
            if (c == '\\' and i + 1 < line.len) {
                i += 2;
                continue;
            }
            if (c == '"') quoted = false;
        } else if (c == '"') {
            quoted = true;
        } else if (c == '/' and i + 1 < line.len and line[i + 1] == '/') {
            return std.mem.trimEnd(u8, line[0..i], " \t");
        }
        i += 1;
    }
    return line;
}

test "stripComment keeps // inside string literals and strips real comments" {
    try std.testing.expectEqualStrings(
        "@const URL = utf8:\"http://host/path\"",
        stripComment("  @const URL = utf8:\"http://host/path\"  "),
    );
    try std.testing.expectEqualStrings(
        "@const P = utf8:\"foo//./bar\"",
        stripComment("@const P = utf8:\"foo//./bar\" // trailing"),
    );
    try std.testing.expectEqualStrings("a = add 1, 2", stripComment("  a = add 1, 2 // note"));
    try std.testing.expectEqualStrings(
        "@const E = utf8:\"a\\\"//b\"",
        stripComment("@const E = utf8:\"a\\\"//b\" // note"),
    );
}

/// InstKind.br is the bare token `br`; a word boundary is required so names
/// like `bravo`, `brk`, `break_*`, `branch_*`, `broadcast_*` stay plain assigns.
/// `br_null` is matched earlier and has '_' at position 2, so it is excluded.
fn isBranch(line: []const u8) bool {
    if (!std.mem.startsWith(u8, line, "br")) return false;
    return line.len == 2 or line[2] == ' ' or line[2] == '\t';
}

/// `@const NAME = ...` is a declaration; `@const_foo(...)` is a plain function
/// name (rosetta 250/475, sa_std/tree_sitter). Require a word boundary.
fn isConstDecl(line: []const u8) bool {
    if (!std.mem.startsWith(u8, line, "@const")) return false;
    return line.len == 6 or line[6] == ' ' or line[6] == '\t';
}

fn isOwnershipMarker(line: []const u8) bool {
    return line.len > 1 and (line[0] == '!' or line[0] == '^');
}

fn expandDest(line: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, line, "EXPAND")) return null;
    const rest = std.mem.trimStart(u8, line["EXPAND".len..], " \t");
    if (rest.len == 0) return null;
    const end = std.mem.indexOfScalar(u8, rest, ',') orelse rest.len;
    const dest = std.mem.trim(u8, rest[0..end], " \t");
    return if (dest.len > 0) dest else null;
}

fn isMacroDecl(line: []const u8) bool {
    return std.mem.startsWith(u8, line, "[MACRO]") or std.mem.startsWith(u8, line, "[END_MACRO]");
}

fn plainName(name: []const u8) []const u8 {
    if (name.len > 1 and (name[0] == '%' or name[0] == '@')) return name[1..];
    return name;
}

fn splitOperandList(text: []const u8, allocator: std.mem.Allocator) !std.array_list.Managed([]const u8) {
    var list = std.array_list.Managed([]const u8).init(allocator);
    var it = std.mem.splitScalar(u8, text, ',');
    while (it.next()) |part| {
        const trimmed = std.mem.trim(u8, part, " \t");
        if (trimmed.len != 0) try list.append(trimmed);
    }
    return list;
}

/// Symbolic struct-field offsets from the sa_std `.sal` `#def`s
/// (e.g. `Vec_ptr = +0`, `Vec_cap = +8`, `Vec_len = +16`). The `.sa`
/// text keeps these names (`load v+Vec_len`); the numeric form is
/// only used by record literals (`r+8`). Without this table every
/// field resolved to offset 0 (the old `catch 0`), so `v+Vec_len`
/// and `v+Vec_ptr` collided on the same frame slot and a Vec push
/// overwrote its own data pointer with the length (t100k vec_0_2).
/// Generated from sa_std `*.sal`; keep in sync when a layout changes.
const field_offsets = [_]struct { name: []const u8, off: i64 }{
    .{ .name = "AddrParseError_kind", .off = 0 },
    .{ .name = "AllocLayout_align", .off = 8 },
    .{ .name = "AllocLayout_size", .off = 0 },
    .{ .name = "AnyRef_ptr", .off = 16 },
    .{ .name = "AnyRef_type_hi", .off = 8 },
    .{ .name = "AnyRef_type_lo", .off = 0 },
    .{ .name = "ArcBox_data", .off = 16 },
    .{ .name = "ArcBox_strong", .off = 0 },
    .{ .name = "ArcBox_weak", .off = 8 },
    .{ .name = "AsciiChar_value", .off = 0 },
    .{ .name = "AssertUnwindSafeU64_value", .off = 0 },
    .{ .name = "AtomicBool_value", .off = 0 },
    .{ .name = "AtomicI16_value", .off = 0 },
    .{ .name = "AtomicI32_value", .off = 0 },
    .{ .name = "AtomicI64_value", .off = 0 },
    .{ .name = "AtomicI8_value", .off = 0 },
    .{ .name = "AtomicIsize_value", .off = 0 },
    .{ .name = "AtomicOrdering_value", .off = 0 },
    .{ .name = "AtomicPtr_value", .off = 0 },
    .{ .name = "AtomicU16_value", .off = 0 },
    .{ .name = "AtomicU32_value", .off = 0 },
    .{ .name = "AtomicU64_value", .off = 0 },
    .{ .name = "AtomicU8_value", .off = 0 },
    .{ .name = "AtomicUsize_value", .off = 0 },
    .{ .name = "BTreeMapEntry_key_len", .off = 8 },
    .{ .name = "BTreeMapEntry_key_ptr", .off = 0 },
    .{ .name = "BTreeMapEntry_value", .off = 16 },
    .{ .name = "BTreeMap_cap", .off = 8 },
    .{ .name = "BTreeMap_entries", .off = 0 },
    .{ .name = "BTreeMap_len", .off = 16 },
    .{ .name = "BTreeSet_cap", .off = 8 },
    .{ .name = "BTreeSet_entries", .off = 0 },
    .{ .name = "BTreeSet_len", .off = 16 },
    .{ .name = "BarrierWaitResult_is_leader", .off = 0 },
    .{ .name = "Barrier_count", .off = 8 },
    .{ .name = "Barrier_n", .off = 0 },
    .{ .name = "BinaryHeap_buf", .off = 0 },
    .{ .name = "BinaryHeap_cap", .off = 8 },
    .{ .name = "BinaryHeap_len", .off = 16 },
    .{ .name = "BorrowMut_ptr", .off = 0 },
    .{ .name = "BorrowRef_ptr", .off = 0 },
    .{ .name = "BoundU64Ref_ptr", .off = 8 },
    .{ .name = "BoundU64Ref_tag", .off = 0 },
    .{ .name = "BoundU64_tag", .off = 0 },
    .{ .name = "BoundU64_value", .off = 8 },
    .{ .name = "BoundUsize_tag", .off = 0 },
    .{ .name = "BoundUsize_value", .off = 8 },
    .{ .name = "Box_value", .off = 0 },
    .{ .name = "CellU64_value", .off = 0 },
    .{ .name = "Cell_value", .off = 0 },
    .{ .name = "CmpReverseI64_value", .off = 0 },
    .{ .name = "CmpReverseU64_value", .off = 0 },
    .{ .name = "Condvar_notify", .off = 8 },
    .{ .name = "Condvar_waiters", .off = 0 },
    .{ .name = "ContextBuilder_data", .off = 24 },
    .{ .name = "ContextBuilder_ext", .off = 16 },
    .{ .name = "ContextBuilder_local_waker", .off = 8 },
    .{ .name = "ContextBuilder_waker", .off = 0 },
    .{ .name = "Context_data", .off = 24 },
    .{ .name = "Context_ext", .off = 16 },
    .{ .name = "Context_local_waker", .off = 8 },
    .{ .name = "Context_waker", .off = 0 },
    .{ .name = "ControlFlowU64_tag", .off = 0 },
    .{ .name = "ControlFlowU64_value", .off = 8 },
    .{ .name = "CowSlice_len", .off = 16 },
    .{ .name = "CowSlice_ptr", .off = 8 },
    .{ .name = "CowSlice_tag", .off = 0 },
    .{ .name = "DecodeUtf16Error_unpaired_surrogate", .off = 0 },
    .{ .name = "DefaultHasher_state", .off = 0 },
    .{ .name = "Derive_RESULT", .off = 0 },
    .{ .name = "Dispatch_payload", .off = 8 },
    .{ .name = "Dispatch_tag", .off = 0 },
    .{ .name = "Duration_nanos", .off = 0 },
    .{ .name = "Dyn_data", .off = 0 },
    .{ .name = "Dyn_vtable", .off = 8 },
    .{ .name = "ErrorRef_code", .off = 16 },
    .{ .name = "ErrorRef_msg_len", .off = 32 },
    .{ .name = "ErrorRef_msg_ptr", .off = 24 },
    .{ .name = "ErrorRef_source", .off = 40 },
    .{ .name = "ErrorRef_type_hi", .off = 8 },
    .{ .name = "ErrorRef_type_lo", .off = 0 },
    .{ .name = "Executor_len", .off = 8 },
    .{ .name = "Executor_tasks", .off = 0 },
    .{ .name = "FromBytesWithNulError_kind", .off = 0 },
    .{ .name = "FromBytesWithNulError_position", .off = 8 },
    .{ .name = "FromUtf16Error_kind", .off = 0 },
    .{ .name = "FromUtf8Error_bytes", .off = 0 },
    .{ .name = "FromUtf8Error_error", .off = 24 },
    .{ .name = "FutureEither_left", .off = 8 },
    .{ .name = "FutureEither_right", .off = 16 },
    .{ .name = "FutureEither_side", .off = 0 },
    .{ .name = "FutureJoin2State_left", .off = 0 },
    .{ .name = "FutureJoin2State_left_done", .off = 32 },
    .{ .name = "FutureJoin2State_left_value", .off = 16 },
    .{ .name = "FutureJoin2State_right", .off = 8 },
    .{ .name = "FutureJoin2State_right_done", .off = 40 },
    .{ .name = "FutureJoin2State_right_value", .off = 24 },
    .{ .name = "FuturePair_left", .off = 0 },
    .{ .name = "FuturePair_right", .off = 8 },
    .{ .name = "FuturePollSlot", .off = 0 },
    .{ .name = "FutureSelect2State_left", .off = 0 },
    .{ .name = "FutureSelect2State_right", .off = 8 },
    .{ .name = "FutureSelect2State_winner", .off = 16 },
    .{ .name = "Future_data", .off = 0 },
    .{ .name = "Future_vtable", .off = 8 },
    .{ .name = "GrowVec_len", .off = 8 },
    .{ .name = "GrowVec_max", .off = 16 },
    .{ .name = "GrowVec_ptr", .off = 0 },
    .{ .name = "GrowVec_rsv", .off = 24 },
    .{ .name = "HashMapSlot_hash", .off = 0 },
    .{ .name = "HashMapSlot_key", .off = 8 },
    .{ .name = "HashMapSlot_state", .off = 24 },
    .{ .name = "HashMapSlot_value", .off = 16 },
    .{ .name = "HashMap_cap", .off = 8 },
    .{ .name = "HashMap_len", .off = 16 },
    .{ .name = "HashMap_seed", .off = 32 },
    .{ .name = "HashMap_slots", .off = 0 },
    .{ .name = "HashMap_tombs", .off = 24 },
    .{ .name = "HashSetSlot_hash", .off = 0 },
    .{ .name = "HashSetSlot_key", .off = 8 },
    .{ .name = "HashSetSlot_state", .off = 24 },
    .{ .name = "HashSetSlot_value", .off = 16 },
    .{ .name = "HashSet_cap", .off = 8 },
    .{ .name = "HashSet_len", .off = 16 },
    .{ .name = "HashSet_slots", .off = 0 },
    .{ .name = "HashSet_tombs", .off = 24 },
    .{ .name = "Instant_nanos", .off = 0 },
    .{ .name = "IntoStringError_cstring", .off = 0 },
    .{ .name = "IntoStringError_utf8_error", .off = 16 },
    .{ .name = "IoCursor_len", .off = 8 },
    .{ .name = "IoCursor_pos", .off = 16 },
    .{ .name = "IoCursor_ptr", .off = 0 },
    .{ .name = "IoRepeat_byte", .off = 0 },
    .{ .name = "IoSliceMut_len", .off = 8 },
    .{ .name = "IoSliceMut_ptr", .off = 0 },
    .{ .name = "IoSlice_len", .off = 8 },
    .{ .name = "IoSlice_ptr", .off = 0 },
    .{ .name = "IoTake_cursor", .off = 0 },
    .{ .name = "IoTake_limit", .off = 8 },
    .{ .name = "Iter_index", .off = 16 },
    .{ .name = "Iter_len", .off = 8 },
    .{ .name = "Iter_ptr", .off = 0 },
    .{ .name = "JoinHandle_handle", .off = 0 },
    .{ .name = "JoinHandle_result", .off = 8 },
    .{ .name = "LazyLock_state", .off = 0 },
    .{ .name = "LazyLock_value", .off = 8 },
    .{ .name = "LinkedListNode_next", .off = 8 },
    .{ .name = "LinkedListNode_prev", .off = 0 },
    .{ .name = "LinkedListNode_value", .off = 16 },
    .{ .name = "LinkedList_head", .off = 0 },
    .{ .name = "LinkedList_len", .off = 16 },
    .{ .name = "LinkedList_tail", .off = 8 },
    .{ .name = "LocalWaker_data", .off = 0 },
    .{ .name = "LocalWaker_raw_data", .off = 0 },
    .{ .name = "LocalWaker_raw_vtable", .off = 8 },
    .{ .name = "LocalWaker_vtable", .off = 8 },
    .{ .name = "MAsyncCancelToken_cancelled", .off = 0 },
    .{ .name = "MAsyncGroup_cancel", .off = 0 },
    .{ .name = "MAsyncGroup_children", .off = 8 },
    .{ .name = "MAsyncGroup_completed", .off = 16 },
    .{ .name = "MAsyncGroup_error", .off = 32 },
    .{ .name = "MAsyncGroup_failed", .off = 24 },
    .{ .name = "MAsyncGroup_state", .off = 40 },
    .{ .name = "MAsyncTask_cancel", .off = 16 },
    .{ .name = "MAsyncTask_context", .off = 8 },
    .{ .name = "MAsyncTask_error", .off = 40 },
    .{ .name = "MAsyncTask_future", .off = 0 },
    .{ .name = "MAsyncTask_result", .off = 32 },
    .{ .name = "MAsyncTask_state", .off = 24 },
    .{ .name = "ManuallyDropU64_value", .off = 0 },
    .{ .name = "MaybeUninitU64_value", .off = 0 },
    .{ .name = "MockIo_buf", .off = 0 },
    .{ .name = "MockIo_cap", .off = 8 },
    .{ .name = "MockIo_len", .off = 16 },
    .{ .name = "MockIo_pos", .off = 24 },
    .{ .name = "MpscList_list", .off = 8 },
    .{ .name = "MpscList_mutex", .off = 0 },
    .{ .name = "MpscReceiver_chan", .off = 0 },
    .{ .name = "MpscSender_chan", .off = 0 },
    .{ .name = "Mpsc_SLOT_ready", .off = 8 },
    .{ .name = "Mpsc_SLOT_value", .off = 0 },
    .{ .name = "Mpsc_cap", .off = 0 },
    .{ .name = "Mpsc_data", .off = 32 },
    .{ .name = "Mpsc_head", .off = 8 },
    .{ .name = "Mpsc_tail", .off = 16 },
    .{ .name = "MutexGuard_data", .off = 8 },
    .{ .name = "MutexGuard_mutex", .off = 0 },
    .{ .name = "Mutex_data", .off = 8 },
    .{ .name = "Mutex_lock", .off = 0 },
    .{ .name = "NetIpAddr_payload", .off = 8 },
    .{ .name = "NetIpAddr_tag", .off = 0 },
    .{ .name = "NetIpv4Addr_a", .off = 0 },
    .{ .name = "NetIpv4Addr_b", .off = 1 },
    .{ .name = "NetIpv4Addr_c", .off = 2 },
    .{ .name = "NetIpv4Addr_d", .off = 3 },
    .{ .name = "NetIpv6Addr_s0", .off = 0 },
    .{ .name = "NetIpv6Addr_s1", .off = 2 },
    .{ .name = "NetIpv6Addr_s2", .off = 4 },
    .{ .name = "NetIpv6Addr_s3", .off = 6 },
    .{ .name = "NetIpv6Addr_s4", .off = 8 },
    .{ .name = "NetIpv6Addr_s5", .off = 10 },
    .{ .name = "NetIpv6Addr_s6", .off = 12 },
    .{ .name = "NetIpv6Addr_s7", .off = 14 },
    .{ .name = "NetSocketAddrV4_ip", .off = 0 },
    .{ .name = "NetSocketAddrV4_port", .off = 4 },
    .{ .name = "NetSocketAddrV6_flowinfo", .off = 20 },
    .{ .name = "NetSocketAddrV6_ip", .off = 0 },
    .{ .name = "NetSocketAddrV6_port", .off = 16 },
    .{ .name = "NetSocketAddrV6_scope_id", .off = 24 },
    .{ .name = "NetSocketAddr_payload", .off = 8 },
    .{ .name = "NetSocketAddr_tag", .off = 0 },
    .{ .name = "NetTcpIncoming_listener", .off = 0 },
    .{ .name = "NonNull_ptr", .off = 0 },
    .{ .name = "NonZeroI16_value", .off = 0 },
    .{ .name = "NonZeroI32_value", .off = 0 },
    .{ .name = "NonZeroI64_value", .off = 0 },
    .{ .name = "NonZeroI8_value", .off = 0 },
    .{ .name = "NonZeroIsize_value", .off = 0 },
    .{ .name = "NonZeroU16_value", .off = 0 },
    .{ .name = "NonZeroU32_value", .off = 0 },
    .{ .name = "NonZeroU64_value", .off = 0 },
    .{ .name = "NonZeroU8_value", .off = 0 },
    .{ .name = "NonZeroUsize_value", .off = 0 },
    .{ .name = "NulError_bytes", .off = 0 },
    .{ .name = "NulError_position", .off = 24 },
    .{ .name = "Obj_VTABLE", .off = 0 },
    .{ .name = "OnceLock_state", .off = 0 },
    .{ .name = "OnceLock_value", .off = 8 },
    .{ .name = "OnceState_poisoned", .off = 0 },
    .{ .name = "OnceState_set_state_to", .off = 4 },
    .{ .name = "Once_state", .off = 0 },
    .{ .name = "Once_value", .off = 8 },
    .{ .name = "OptionPairU64_tag", .off = 0 },
    .{ .name = "OptionPairU64_value1", .off = 8 },
    .{ .name = "OptionPairU64_value2", .off = 16 },
    .{ .name = "Option_tag", .off = 0 },
    .{ .name = "Option_value", .off = 8 },
    .{ .name = "PanicLocation_column", .off = 20 },
    .{ .name = "PanicLocation_file", .off = 0 },
    .{ .name = "PanicLocation_file_len", .off = 8 },
    .{ .name = "PanicLocation_file_ptr", .off = 0 },
    .{ .name = "PanicLocation_line", .off = 16 },
    .{ .name = "ParseCharError_kind", .off = 0 },
    .{ .name = "ParseFloatError_kind", .off = 0 },
    .{ .name = "ParseIntError_code", .off = 0 },
    .{ .name = "ParseIntError_msg", .off = 8 },
    .{ .name = "PendingFuture_marker", .off = 0 },
    .{ .name = "PinMut_ptr", .off = 0 },
    .{ .name = "Pin_ptr", .off = 0 },
    .{ .name = "PluginAsyncOp_cancelled", .off = 48 },
    .{ .name = "PluginAsyncOp_deadline_ms", .off = 40 },
    .{ .name = "PluginAsyncOp_error", .off = 32 },
    .{ .name = "PluginAsyncOp_handle", .off = 0 },
    .{ .name = "PluginAsyncOp_owned", .off = 56 },
    .{ .name = "PluginAsyncOp_state", .off = 8 },
    .{ .name = "PluginAsyncOp_status", .off = 16 },
    .{ .name = "PluginAsyncOp_value", .off = 24 },
    .{ .name = "PoisonErrorU64_data", .off = 0 },
    .{ .name = "PollFnFuture_data", .off = 0 },
    .{ .name = "PollFnFuture_poll_fn", .off = 8 },
    .{ .name = "PollFnFuture_vtable", .off = 8 },
    .{ .name = "PollOptionResult_err", .off = 32 },
    .{ .name = "PollOptionResult_ok", .off = 24 },
    .{ .name = "PollOptionResult_option_tag", .off = 8 },
    .{ .name = "PollOptionResult_poll_tag", .off = 0 },
    .{ .name = "PollOptionResult_result_tag", .off = 16 },
    .{ .name = "PollResult_err", .off = 24 },
    .{ .name = "PollResult_ok", .off = 16 },
    .{ .name = "PollResult_poll_tag", .off = 0 },
    .{ .name = "PollResult_result_tag", .off = 8 },
    .{ .name = "Poll_tag", .off = 0 },
    .{ .name = "Poll_value", .off = 8 },
    .{ .name = "ProcessExitStatus_code", .off = 0 },
    .{ .name = "ProcessExitStatus_raw", .off = 4 },
    .{ .name = "ProcessOutput_status", .off = 0 },
    .{ .name = "ProcessOutput_stderr", .off = 16 },
    .{ .name = "ProcessOutput_stdout", .off = 8 },
    .{ .name = "ProcessStdio_kind", .off = 0 },
    .{ .name = "RandomState_k0", .off = 0 },
    .{ .name = "RandomState_k1", .off = 8 },
    .{ .name = "RangeFromU64_start", .off = 0 },
    .{ .name = "RangeFromUsize_start", .off = 0 },
    .{ .name = "RangeInclusiveU64_end", .off = 8 },
    .{ .name = "RangeInclusiveU64_exhausted", .off = 16 },
    .{ .name = "RangeInclusiveU64_start", .off = 0 },
    .{ .name = "RangeInclusiveUsize_end", .off = 8 },
    .{ .name = "RangeInclusiveUsize_exhausted", .off = 16 },
    .{ .name = "RangeInclusiveUsize_start", .off = 0 },
    .{ .name = "RangeToInclusiveU64_end", .off = 0 },
    .{ .name = "RangeToInclusiveUsize_end", .off = 0 },
    .{ .name = "RangeToU64_end", .off = 0 },
    .{ .name = "RangeToUsize_end", .off = 0 },
    .{ .name = "RangeU64_end", .off = 8 },
    .{ .name = "RangeU64_start", .off = 0 },
    .{ .name = "RangeUsize_end", .off = 8 },
    .{ .name = "RangeUsize_start", .off = 0 },
    .{ .name = "RawWakerVTable_clone", .off = 0 },
    .{ .name = "RawWakerVTable_drop", .off = 24 },
    .{ .name = "RawWakerVTable_wake", .off = 8 },
    .{ .name = "RawWakerVTable_wake_by_ref", .off = 16 },
    .{ .name = "RawWaker_data", .off = 0 },
    .{ .name = "RawWaker_vtable", .off = 8 },
    .{ .name = "RcBox_data", .off = 16 },
    .{ .name = "RcBox_strong", .off = 0 },
    .{ .name = "RcBox_weak", .off = 8 },
    .{ .name = "ReadyFuture_state", .off = 0 },
    .{ .name = "ReadyFuture_value", .off = 8 },
    .{ .name = "RecvTimeoutError_kind", .off = 0 },
    .{ .name = "RefCellU64_borrows", .off = 8 },
    .{ .name = "RefCellU64_value", .off = 0 },
    .{ .name = "RefCell_borrows", .off = 4 },
    .{ .name = "RefCell_value", .off = 0 },
    .{ .name = "Result_err", .off = 16 },
    .{ .name = "Result_ok", .off = 8 },
    .{ .name = "Result_tag", .off = 0 },
    .{ .name = "RwLockReadGuard_data", .off = 8 },
    .{ .name = "RwLockReadGuard_rwlock", .off = 0 },
    .{ .name = "RwLockWriteGuard_data", .off = 8 },
    .{ .name = "RwLockWriteGuard_rwlock", .off = 0 },
    .{ .name = "RwLock_data", .off = 8 },
    .{ .name = "RwLock_readers", .off = 0 },
    .{ .name = "RwLock_writing", .off = 4 },
    .{ .name = "SaFmtBuffer_cap", .off = 16 },
    .{ .name = "SaFmtBuffer_len", .off = 8 },
    .{ .name = "SaFmtBuffer_ptr", .off = 0 },
    .{ .name = "SaFmtOptions_base", .off = 0 },
    .{ .name = "SaFmtOptions_fill_byte", .off = 16 },
    .{ .name = "SaFmtOptions_flags", .off = 12 },
    .{ .name = "SaFmtOptions_min_width", .off = 4 },
    .{ .name = "SaFmtOptions_precision", .off = 8 },
    .{ .name = "SaFsMetadata_created_unix_sec", .off = 24 },
    .{ .name = "SaFsMetadata_kind", .off = 0 },
    .{ .name = "SaFsMetadata_len", .off = 8 },
    .{ .name = "SaFsMetadata_modified_unix_sec", .off = 16 },
    .{ .name = "SaFsMetadata_permissions", .off = 4 },
    .{ .name = "SaFsPermissions_mode", .off = 0 },
    .{ .name = "SaFsReadBuffer_cap", .off = 16 },
    .{ .name = "SaFsReadBuffer_len", .off = 8 },
    .{ .name = "SaFsReadBuffer_ptr", .off = 0 },
    .{ .name = "SaIoBuffer_cap", .off = 16 },
    .{ .name = "SaIoBuffer_len", .off = 8 },
    .{ .name = "SaIoBuffer_ptr", .off = 0 },
    .{ .name = "SaNetAddr_family", .off = 0 },
    .{ .name = "SaNetAddr_host_len", .off = 16 },
    .{ .name = "SaNetAddr_host_ptr", .off = 8 },
    .{ .name = "SaNetAddr_port", .off = 4 },
    .{ .name = "SaNetAddr_scope_id", .off = 24 },
    .{ .name = "SaNetError_code", .off = 0 },
    .{ .name = "SaNetError_platform", .off = 4 },
    .{ .name = "SaNetError_raw", .off = 8 },
    .{ .name = "SaNetError_status", .off = 12 },
    .{ .name = "SaNetIov_base", .off = 0 },
    .{ .name = "SaNetIov_len", .off = 8 },
    .{ .name = "SaProcessArgv_data", .off = 0 },
    .{ .name = "SaProcessArgv_len", .off = 8 },
    .{ .name = "SaRegexGroup_len", .off = 8 },
    .{ .name = "SaRegexGroup_ptr", .off = 0 },
    .{ .name = "SaRegexMatch_group_count", .off = 4 },
    .{ .name = "SaRegexMatch_groups", .off = 8 },
    .{ .name = "SaRegexMatch_matched", .off = 0 },
    .{ .name = "SaTermEpollEvent_data", .off = 8 },
    .{ .name = "SaTermEpollEvent_events", .off = 0 },
    .{ .name = "SaTermWinsize_col", .off = 2 },
    .{ .name = "SaTermWinsize_row", .off = 0 },
    .{ .name = "SaTermWinsize_xpixel", .off = 4 },
    .{ .name = "SaTermWinsize_ypixel", .off = 6 },
    .{ .name = "SaturatingI64_value", .off = 0 },
    .{ .name = "SaturatingU64_value", .off = 0 },
    .{ .name = "SendErrorU64_value", .off = 0 },
    .{ .name = "Slice_len", .off = 8 },
    .{ .name = "Slice_ptr", .off = 0 },
    .{ .name = "SystemTimeError_duration", .off = 0 },
    .{ .name = "SystemTime_nanos", .off = 0 },
    .{ .name = "Task_context", .off = 8 },
    .{ .name = "Task_future", .off = 0 },
    .{ .name = "Task_result", .off = 16 },
    .{ .name = "Task_state", .off = 24 },
    .{ .name = "Ticket_flags", .off = 7 },
    .{ .name = "Ticket_op_code", .off = 4 },
    .{ .name = "Ticket_pad", .off = 20 },
    .{ .name = "Ticket_payload", .off = 8 },
    .{ .name = "Ticket_payload_len", .off = 16 },
    .{ .name = "Ticket_proto", .off = 6 },
    .{ .name = "Ticket_slot_id", .off = 0 },
    .{ .name = "TimeDate_day", .off = 19 },
    .{ .name = "TimeDate_hour", .off = 20 },
    .{ .name = "TimeDate_millisecond", .off = 24 },
    .{ .name = "TimeDate_minute", .off = 21 },
    .{ .name = "TimeDate_month", .off = 18 },
    .{ .name = "TimeDate_second", .off = 22 },
    .{ .name = "TimeDate_unix_ms", .off = 0 },
    .{ .name = "TimeDate_unix_ns", .off = 8 },
    .{ .name = "TimeDate_year", .off = 16 },
    .{ .name = "TryFromIntError_code", .off = 0 },
    .{ .name = "TryFromSliceError_code", .off = 0 },
    .{ .name = "TryLockErrorU64_data", .off = 8 },
    .{ .name = "TryLockErrorU64_kind", .off = 0 },
    .{ .name = "TryLockErrorU64_poison", .off = 8 },
    .{ .name = "TryRecvError_kind", .off = 0 },
    .{ .name = "TryReserveErrorKind_kind", .off = 0 },
    .{ .name = "TryReserveErrorKind_layout", .off = 8 },
    .{ .name = "TrySendErrorU64_kind", .off = 0 },
    .{ .name = "TrySendErrorU64_value", .off = 8 },
    .{ .name = "TypeId_hi", .off = 8 },
    .{ .name = "TypeId_lo", .off = 0 },
    .{ .name = "Utf8Error_error_len", .off = 8 },
    .{ .name = "Utf8Error_valid_up_to", .off = 0 },
    .{ .name = "VecDeque_buf", .off = 0 },
    .{ .name = "VecDeque_cap", .off = 8 },
    .{ .name = "VecDeque_head", .off = 16 },
    .{ .name = "VecDeque_len", .off = 24 },
    .{ .name = "Vec_cap", .off = 8 },
    .{ .name = "Vec_data", .off = 0 },
    .{ .name = "Vec_len", .off = 16 },
    .{ .name = "Vec_ptr", .off = 0 },
    .{ .name = "WakeWakeByRefSlot", .off = 8 },
    .{ .name = "WakeWakeSlot", .off = 0 },
    .{ .name = "Wake_data", .off = 0 },
    .{ .name = "Wake_vtable", .off = 8 },
    .{ .name = "WakerCloneSlot", .off = 0 },
    .{ .name = "WakerDropSlot", .off = 24 },
    .{ .name = "WakerWakeByRefSlot", .off = 16 },
    .{ .name = "WakerWakeSlot", .off = 8 },
    .{ .name = "Waker_data", .off = 0 },
    .{ .name = "Waker_raw_data", .off = 0 },
    .{ .name = "Waker_raw_vtable", .off = 8 },
    .{ .name = "Waker_vtable", .off = 8 },
    .{ .name = "WeakBox_data", .off = 16 },
    .{ .name = "WeakBox_strong", .off = 0 },
    .{ .name = "WeakBox_weak", .off = 8 },
    .{ .name = "WrappingI64_value", .off = 0 },
    .{ .name = "WrappingU32_value", .off = 0 },
    .{ .name = "WrappingU64_value", .off = 0 },
};

fn fieldOffset(name: []const u8) ?i64 {
    for (field_offsets) |f| {
        if (std.mem.eql(u8, f.name, name)) return f.off;
    }
    return null;
}

fn parseOperand(tok_in: []const u8) Operand {
    var tok = std.mem.trim(u8, tok_in, " \t");
    // Capability prefixes on call/param operands (ebnf_cn.md:23): ^move and
    // *raw are bit copies in this backend; &borrow is handled below.
    // Instances: sa_std/core/sa_core.sa:59 `panic_msg(103, *%msg_ptr, ...)`.
    if (tok.len > 1 and (tok[0] == '^' or tok[0] == '*')) tok = std.mem.trim(u8, tok[1..], " \t");
    if (tok.len == 0) return .{ .imm = 0 };
    if (tok[0] == '&') return .{ .addr = plainName(std.mem.trim(u8, tok[1..], " \t")) };
    if (std.mem.indexOfScalar(u8, tok, '+')) |plus| {
        const name = std.mem.trim(u8, tok[0..plus], " \t");
        const off_text = std.mem.trim(u8, tok[plus + 1 ..], " \t");
        const off = std.fmt.parseInt(i64, off_text, 10) catch fieldOffset(off_text) orelse 0;
        return .{ .slot = .{ .name = name, .off = off } };
    }
    if (std.fmt.parseInt(i64, tok, 10)) |value| return .{ .imm = value } else |_| {}
    // SA u64 literals above i64::max keep their full bit pattern.
    if (std.fmt.parseInt(u64, tok, 10)) |value| return .{ .imm = @bitCast(value) } else |_| {}
    if (std.mem.indexOfAny(u8, tok, ".eE") != null) {
        if (std.fmt.parseFloat(f64, tok)) |value| return .{ .float = value } else |_| {}
    }
    return .{ .variable = tok };
}

/// Resolve `stack_alloc`/`alloc` size. Numeric literals arrive through #def
/// expansion; this table covers sa_std .sal size constants that can still
/// appear as bare symbols in a flattened .sa (slice.sal:1, hash.sal:1).
/// A genuinely runtime-sized operand (e.g. `stack_alloc elem_size`) would
/// need a dynamic frame, which the fixed-frame emitter cannot express
/// (GAPS_T4.md E); it conservatively reserves one slot.
fn stackAllocSize(text_in: []const u8) i64 {
    const text = std.mem.trim(u8, text_in, " \t");
    if (std.fmt.parseInt(i64, text, 10)) |n| return @max(n, 8) else |_| {}
    const known = [_]struct { name: []const u8, size: i64 }{
        .{ .name = "Slice_SIZE", .size = 16 },
        .{ .name = "DefaultHasher_SIZE", .size = 8 },
    };
    for (known) |k| if (std.mem.eql(u8, text, k.name)) return k.size;
    return 8;
}

fn isDynamicStackSize(text_in: []const u8) bool {
    const text = std.mem.trim(u8, text_in, " \t");
    if (std.fmt.parseInt(i64, text, 10)) |_| return false else |_| {}
    return !std.mem.eql(u8, text, "Slice_SIZE") and !std.mem.eql(u8, text, "DefaultHasher_SIZE");
}

fn collectVarNames(func: *Func, raw: []const u8) !void {
    const line = stripComment(raw);
    if (line.len == 0 or isOwnershipMarker(line) or isMacroDecl(line) or std.mem.endsWith(u8, line, ":")) return;
    if (expandDest(line)) |dest| {
        // seg-63 pointer builtins write their result into the FIRST macro
        // argument, not into a slot named after the macro. Reserving the
        // macro name leaves the real dest at offset 0 (%rbp), where a
        // PTR_BYTE_AT write would clobber the saved frame pointer.
        // expandDest returns the macro name plus its first operand ("PTR_X
        // tmp"), so match on the macro-name prefix.
        const ptr_builtin = std.mem.startsWith(u8, dest, "PTR_WRITE_U64 ") or
            std.mem.startsWith(u8, dest, "PTR_READ_U64 ") or
            std.mem.startsWith(u8, dest, "PTR_BYTE_ADD ") or
            std.mem.startsWith(u8, dest, "PTR_BYTE_AT ") or
            std.mem.startsWith(u8, dest, "PTR_SCAN_U8 ") or
            std.mem.startsWith(u8, dest, "PTR_SCAN_U8_PAIR ") or
            std.mem.startsWith(u8, dest, "PTR_SKIP_WS ") or
            std.mem.startsWith(u8, dest, "PTR_WRITE_NODE ");
        if (ptr_builtin) {
            const rest = std.mem.trimStart(u8, line["EXPAND".len..], " \t");
            const sp = std.mem.indexOfScalar(u8, rest, ' ') orelse rest.len;
            const tail = std.mem.trimStart(u8, rest[sp..], " \t");
            const end = std.mem.indexOfScalar(u8, tail, ',') orelse tail.len;
            const out_name = plainName(std.mem.trim(u8, tail[0..end], " \t"));
            if (out_name.len > 0 and isIdentChar(out_name[0])) _ = try func.reserve(out_name, 8);
        } else if (isIdentChar(dest[0])) _ = try func.reserve(dest, 8);
        return;
    }
    if (std.mem.startsWith(u8, line, "store ")) {
        const rest = line[6..];
        if (std.mem.indexOfScalar(u8, rest, ',')) |comma| {
            const target = parseOperand(rest[0..comma]);
            if (target == .slot) _ = try func.reserve(target.slot.name, 8);
        }
        return;
    }
    if (std.mem.indexOfScalar(u8, line, '=')) |eq| {
        const dests = std.mem.trim(u8, line[0..eq], " \t");
        const rhs = std.mem.trim(u8, line[eq + 1 ..], " \t");
        const stack_expr: ?[]const u8 = if (std.mem.startsWith(u8, rhs, "stack_alloc"))
            std.mem.trim(u8, rhs["stack_alloc".len..], " \t")
        else
            null;
        const dynamic = if (stack_expr) |e| isDynamicStackSize(e) else false;
        var size: i64 = 8;
        if (stack_expr) |e| size = stackAllocSize(e);
        var dest_it = std.mem.splitScalar(u8, dests, ',');
        while (dest_it.next()) |part| {
            const dest = std.mem.trim(u8, part, " \t");
            if (dest.len > 0 and isIdentChar(dest[0])) {
                _ = try func.reserve(dest, size);
                if (std.mem.startsWith(u8, rhs, "alloc ")) try func.heap_vars.put(dest, {});
                if (stack_expr != null and !dynamic) try func.stack_vars.put(dest, {});
                if (dynamic) {
                    // The slot holds the runtime pointer, not the bytes.
                    try func.heap_vars.put(dest, {});
                    try func.dyn_stack.put(dest, stack_expr.?);
                }
            }
        }
    }
}

/// `@test "quoted name"():` needs a stable GNU-as label. Keep identifier
/// characters, map everything else to '_', and prefix a sequence number so
/// several quoted test names cannot collide.
fn declLabel(allocator: std.mem.Allocator, name: []const u8, seq: usize) ![]const u8 {
    var out = std.array_list.Managed(u8).init(allocator);
    for (name) |c| {
        if (std.ascii.isAlphanumeric(c) or c == '_' or c == '$')
            try out.append(c)
        else
            try out.append('_');
    }
    return try std.fmt.allocPrint(allocator, "sa_test_{d}_{s}", .{ seq, out.items });
}

/// SEG70: collect the identifiers mentioned on one source line. Tokenising
/// once per line keeps the liveness pass linear in the source size instead of
/// O(vars x lines). `%`/`$` are part of an identifier here (macro params).
fn lineTokens(line: []const u8, out: *std.array_list.Managed([]const u8)) !void {
    out.clearRetainingCapacity();
    var i: usize = 0;
    while (i < line.len) {
        if (isIdentChar(line[i])) {
            const start = i;
            i += 1;
            while (i < line.len and isIdentChar(line[i])) i += 1;
            try out.append(line[start..i]);
        } else i += 1;
    }
}

/// SEG86: collect `(src, dst)` body-index pairs for every loop back-edge.
/// The emitter lays blocks out in source order, so a branch whose target
/// label is defined earlier in `func.body` is a back-edge. Only source-level
/// labels/branches matter here: intrinsic loops (`PTR_SCAN_U8` et al.) use
/// synthetic labels generated at emission time and keep their state in
/// registers, never in `func.var_offsets`.
const BackEdge = struct { src: usize, dst: usize };

fn collectBackEdges(func: *Func, allocator: std.mem.Allocator) !std.array_list.Managed(BackEdge) {
    var edges = std.array_list.Managed(BackEdge).init(allocator);
    errdefer edges.deinit();

    var label_pos = std.StringHashMap(usize).init(allocator);
    defer label_pos.deinit();
    for (func.body.items, 0..) |raw, idx| {
        const line = stripComment(raw);
        if (line.len < 2 or line[line.len - 1] != ':') continue;
        const name = std.mem.trim(u8, line[0 .. line.len - 1], " \t");
        if (name.len != 0) try label_pos.put(name, idx);
    }

    for (func.body.items, 0..) |raw, idx| {
        const line = stripComment(raw);
        if (line.len == 0) continue;
        var branch_targets: []const u8 = undefined;
        if (std.mem.startsWith(u8, line, "jmp")) {
            branch_targets = line[3..];
        } else if (std.mem.startsWith(u8, line, "br_null")) {
            const arrow = std.mem.indexOf(u8, line, "->") orelse continue;
            branch_targets = line[arrow + 2 ..];
        } else if (isBranch(line)) {
            const arrow = std.mem.indexOf(u8, line, "->") orelse continue;
            branch_targets = line[arrow + 2 ..];
        } else continue;
        var parts = try splitOperandList(branch_targets, allocator);
        defer parts.deinit();
        for (parts.items) |part| {
            const name = std.mem.trim(u8, part, " \t");
            if (label_pos.get(name)) |dst| {
                if (dst < idx) try edges.append(.{ .src = idx, .dst = dst });
            }
        }
    }
    return edges;
}

/// SEG70: liveness-based stack-slot reuse, done in the emitter because only
/// the emitter knows the source-level variables behind an offset (the seg-57
/// peephole sees GNU-as text and cannot distinguish a dead scalar slot from a
/// stack array or an aliased address).
///
/// The live interval of a variable is the span between its first and last
/// appearance in the function body. Using *appearances* rather than a precise
/// def/use CFG is deliberately conservative for straight-line code: a later
/// mention keeps the slot occupied. That reasoning does NOT hold across a
/// back-edge (SEG86): the back-edge re-executes the loop header, so a value
/// defined before the loop and read in the header is still live after a
/// loop-body temporary's source-order last appearance. A variable whose
/// span overlaps a loop region [dst, src] is therefore marked loop-live and
/// its slot is never donated to another value. Variables whose address is
/// taken are pinned for the whole function.
fn reuseSlots(func: *Func) !void {
    const allocator = func.var_offsets.allocator;
    var back_edges = try collectBackEdges(func, allocator);
    defer back_edges.deinit();
    var tokens = std.array_list.Managed([]const u8).init(allocator);
    defer tokens.deinit();
    const Seen = struct { first: usize, last: usize, pinned: bool = false, loop_live: bool = false };
    var seen = std.StringHashMap(Seen).init(allocator);
    defer seen.deinit();

    // Parameters are spilled by the prologue before the first body line,
    // so their live interval starts at function entry even if the body
    // mentions them only later. Otherwise a short-lived local could reuse
    // (and clobber) a parameter slot before its first body read.
    for (func.params.items) |p| try seen.put(p, .{ .first = 0, .last = 0, .pinned = false });

    for (func.body.items, 0..) |raw, idx| {
        const line = stripComment(raw);
        try lineTokens(line, &tokens);
        for (tokens.items) |tok| {
            if (!func.var_offsets.contains(tok)) continue;
            const gop = try seen.getOrPut(tok);
            if (!gop.found_existing) gop.value_ptr.* = .{ .first = idx, .last = idx };
            gop.value_ptr.last = idx;
        }
        // `&v` (and `&mut v`) leaks the frame address; v's slot must stay put.
        var k: usize = 0;
        while (k < line.len) : (k += 1) {
            if (line[k] != '&') continue;
            var j = k + 1;
            while (j < line.len and (line[j] == ' ' or line[j] == '\t')) j += 1;
            if (j + 4 <= line.len and std.mem.startsWith(u8, line[j..], "mut ")) j += 4;
            const start = j;
            while (j < line.len and isIdentChar(line[j])) j += 1;
            if (j > start) {
                if (seen.getPtr(line[start..j])) |s| s.pinned = true;
            }
        }
    }

    // SEG86: a value whose source-order span overlaps any loop region may be
    // read again after the back-edge re-executes the header. Its slot must not
    // be recycled, even when a loop-body temporary's first appearance is
    // strictly after the value's last appearance in source order.
    if (back_edges.items.len != 0) {
        var lit = seen.iterator();
        while (lit.next()) |e| {
            const s = e.value_ptr;
            for (back_edges.items) |be| {
                if (s.first <= be.src and s.last >= be.dst) {
                    s.loop_live = true;
                    break;
                }
            }
        }
    }

    func.has_write_only = false;
    var wsit = seen.iterator();
    while (wsit.next()) |e| {
        if (e.value_ptr.first == e.value_ptr.last and func.var_offsets.contains(e.key_ptr.*)) {
            func.has_write_only = true;
            break;
        }
    }

    const Span = struct {
        name: []const u8,
        first_idx: usize,
        last_idx: usize,
        off: i64,
        size: i64,
        pinned: bool,
        loop_live: bool,
    };
    var spans = std.array_list.Managed(Span).init(allocator);
    defer spans.deinit();
    var sit = seen.iterator();
    while (sit.next()) |e| {
        const name = e.key_ptr.*;
        try spans.append(.{
            .name = name,
            .first_idx = e.value_ptr.first,
            .last_idx = e.value_ptr.last,
            .off = func.var_offsets.get(name) orelse continue,
            .size = func.var_sizes.get(name) orelse 8,
            .pinned = e.value_ptr.pinned,
            .loop_live = e.value_ptr.loop_live,
        });
    }
    const SpanLess = struct {
        fn lessThan(_: void, a: Span, b: Span) bool {
            if (a.first_idx != b.first_idx) return a.first_idx < b.first_idx;
            return std.mem.lessThan(u8, a.name, b.name);
        }
    };
    std.mem.sort(Span, spans.items, {}, SpanLess.lessThan);

    const Slot = struct { off: i64, last_idx: usize, size: i64, loop_live: bool = false };
    var free_slots = std.array_list.Managed(Slot).init(allocator);
    defer free_slots.deinit();
    for (spans.items) |sp| {
        // Pinned vars keep their original slot and never donate it.
        if (sp.pinned) continue;
        var chosen: ?usize = null;
        for (free_slots.items, 0..) |s, idx| {
            // SEG86: a slot owned by a loop-live value is never a donor. The
            // back-edge can return to a read of that value after this value's
            // source-order last appearance, so `last_idx < first_idx` alone is
            // not sufficient to prove the slot is dead.
            if (!s.loop_live and s.size == sp.size and s.last_idx < sp.first_idx) {
                chosen = idx;
                break;
            }
        }
        if (chosen) |idx| {
            try func.var_offsets.put(sp.name, free_slots.items[idx].off);
            free_slots.items[idx].last_idx = sp.last_idx;
            // A loop-live borrower makes the recycled slot loop-live too.
            if (sp.loop_live) free_slots.items[idx].loop_live = true;
        } else {
            try free_slots.append(.{ .off = sp.off, .last_idx = sp.last_idx, .size = sp.size, .loop_live = sp.loop_live });
        }
    }
    // Frame size follows the lowest offset actually still in use.
    var min_off: i64 = 0;
    var final_it = func.var_offsets.iterator();
    while (final_it.next()) |e| min_off = @min(min_off, e.value_ptr.*);
    func.next_offset = min_off;
}

/// SEG91 step 1: lower the active SA-IR body into machine IR and compute
/// precise CFG liveness. This call is a pure shadow analysis in the identity
/// step: no slot offset, no emitted line and no frame size is read from it.
fn buildMirForFunc(func: *Func) !void {
    const a = func.var_offsets.allocator;
    var inputs = std.array_list.Managed(mir.SlotInput).init(a);
    defer inputs.deinit();
    var it = func.var_offsets.iterator();
    while (it.next()) |e| {
        try inputs.append(.{ .name = e.key_ptr.*, .size = func.var_sizes.get(e.key_ptr.*) orelse 8 });
    }
    var body = std.array_list.Managed([]const u8).init(a);
    defer body.deinit();
    for (func.body.items) |raw| try body.append(stripComment(raw));
    func.mir = try mir.build(a, body.items, inputs.items, .{});
    // Parameters are spilled by the prologue before body line 0. Same rule
    // the legacy reuseSlots applies to its source-order spans.
    for (func.params.items) |p| {
        for (func.mir.?.slots, 0..) |s, i| {
            if (std.mem.eql(u8, s, p)) {
                func.mir.?.intervals[i].first = 0;
                break;
            }
        }
    }
}

/// SEG94 step (b): try to keep MIR slots in callee-saved registers. Slots
/// whose width, address or escape status is not provably scalar stay on the
/// stack. Any function with no allocatable slot falls back to the step-(a)
/// path and is counted in `lsra_fallback_count`.
fn tryLinearScan(func: *Func) !void {
    func.ra_active = false;
    if (!use_linear_scan_ra or !ra_emission_allowed or func.mir == null) {
        lsra_fallback_count += 1;
        return;
    }
    const m = &func.mir.?;
    // SEG94: only straight-line functions are register-allocated. A write
    // back inserted at a control-flow boundary can land after a jump and be
    // skipped, so any CFG edge falls back to the sound step-(a) slot path.
    for (m.ops) |op| {
        if (op.kind == .branch or op.kind == .jump or
            (op.kind == .label and m.back_edges != 0))
        {
            lsra_fallback_count += 1;
            return;
        }
    }
    for (func.body.items) |raw| {
        const l = stripComment(raw);
        if (std.mem.startsWith(u8, l, "call ") or std.mem.startsWith(u8, l, "call_indirect ") or
            std.mem.startsWith(u8, l, "EXPAND "))
        {
            lsra_fallback_count += 1;
            return;
        }
    }
    const n = m.slots.len;
    var ivs = try func.var_offsets.allocator.alloc(lsra.Interval, n);
    defer func.var_offsets.allocator.free(ivs);
    var uses = try func.var_offsets.allocator.alloc([]const usize, n);
    defer func.var_offsets.allocator.free(uses);
    var use_lists = try func.var_offsets.allocator.alloc(std.array_list.Managed(usize), n);
    defer func.var_offsets.allocator.free(use_lists);
    for (use_lists) |*l| l.* = std.array_list.Managed(usize).init(func.var_offsets.allocator);
    defer for (use_lists) |*l| l.deinit();
    for (0..n) |i| {
        const name = m.slots[i];
        const iv = m.intervals[i];
        const w = func.var_width.get(name);
        const scalar = (func.var_sizes.get(name) orelse 8) == 8 and
            func.stack_vars.get(name) == null and func.heap_vars.get(name) == null and
            func.dyn_stack.get(name) == null and
            (w == null or std.mem.eql(u8, w.?, "i64") or std.mem.eql(u8, w.?, "u64") or std.mem.eql(u8, w.?, "ptr"));
        ivs[i] = .{
            .first = if (iv.first > iv.last) std.math.maxInt(usize) else iv.first,
            .last = iv.last,
            .pinned = m.slot_pinned[i] or !scalar,
            .live_at_backedge = iv.live_at_backedge,
        };
        for (m.ops) |op| for (op.uses) |u| {
            if (u == i) try use_lists[i].append(op.pos);
        };
    }
    for (0..n) |i| uses[i] = try use_lists[i].toOwnedSlice();
    defer for (uses) |u| func.var_offsets.allocator.free(u);

    const res = (try lsra.allocate(func.var_offsets.allocator, ivs, uses, true)) orelse {
        lsra_fallback_count += 1;
        return;
    };
    var assigned: usize = 0;
    for (res.slot_reg) |r| if (r != null) {
        assigned += 1;
    };
    if (assigned == 0) {
        lsra.deinit(func.var_offsets.allocator, res);
        lsra_fallback_count += 1;
        return;
    }
    func.ra_regs = res.slot_reg;
    func.ra_active = true;
}

fn frameSize(func: *const Func) i64 {
    return std.mem.alignForward(i64, -func.next_offset, 16);
}

/// Verify that no two distinct variables that were assigned the same frame
/// offset have overlapping precise live intervals. This is the runtime
/// assertion behind the step-2 slot assignment: if MIR liveness were unsound,
/// the checksum would drift; this catches it at emit time.
fn verifyPreciseSharing(func: *const Func) !void {
    const m = &func.mir.?;
    var names = std.array_list.Managed([]const u8).init(func.var_offsets.allocator);
    defer names.deinit();
    var it = func.var_offsets.iterator();
    while (it.next()) |e| try names.append(e.key_ptr.*);
    for (names.items, 0..) |a, i| {
        for (names.items[0..i]) |b| {
            if (func.var_offsets.get(a).? != func.var_offsets.get(b).?) continue;
            const ia = indexOfSlot(m, a) orelse continue;
            const ib = indexOfSlot(m, b) orelse continue;
            if (!m.liveSetsDisjoint(ia, ib)) return error.UnsoundSlotSharing;
        }
    }
}

fn indexOfSlot(m: *const mir.Mir, name: []const u8) ?usize {
    for (m.slots, 0..) |s, i| if (std.mem.eql(u8, s, name)) return i;
    return null;
}

/// SEG91 step 2: linear scan over precise machine-IR live intervals. Same
/// size-class / pinned / back-edge rules as the byte-identical `reuseSlots`,
/// but the live interval is a CFG dataflow result instead of a source-order
/// first/last mention span. Slots with no live point are kept in their own
/// frame slot (their stores are still emitted) and cannot donate or borrow.
fn reuseSlotsPrecise(func: *Func) !void {
    const allocator = func.var_offsets.allocator;
    const m = &func.mir.?;
    const Span = struct {
        name: []const u8,
        first_idx: usize,
        last_idx: usize,
        off: i64,
        size: i64,
        pinned: bool,
        loop_live: bool,
    };
    var spans = std.array_list.Managed(Span).init(allocator);
    defer spans.deinit();
    var it = func.var_offsets.iterator();
    while (it.next()) |e| {
        const name = e.key_ptr.*;
        const idx = indexOfSlot(m, name) orelse continue;
        const iv = m.intervals[idx];
        const dead = iv.first > iv.last;
        const orig = func.orig_offsets.get(name) orelse e.value_ptr.*;
        // A dead slot still has its store emitted, so it must never be
        // donated to (or borrow) a live slot. Keep its own frame offset.
        try spans.append(.{
            .name = name,
            .first_idx = if (dead) 0 else iv.first,
            .last_idx = if (dead) std.math.maxInt(usize) else iv.last,
            .off = orig,
            .size = func.var_sizes.get(name) orelse 8,
            .pinned = m.slot_pinned[idx] or dead,
            .loop_live = m.slot_pinned[idx] or dead or iv.live_at_backedge,
        });
    }
    const SpanLess = struct {
        fn lessThan(_: void, a: Span, b: Span) bool {
            if (a.first_idx != b.first_idx) return a.first_idx < b.first_idx;
            return std.mem.lessThan(u8, a.name, b.name);
        }
    };
    std.mem.sort(Span, spans.items, {}, SpanLess.lessThan);

    const Slot = struct {
        off: i64,
        last_idx: usize,
        size: i64,
        loop_live: bool = false,
        occupants: std.array_list.Managed(usize),
    };
    var free_slots = std.array_list.Managed(Slot).init(allocator);
    defer free_slots.deinit();
    for (spans.items) |sp| {
        if (sp.pinned) continue;
        var chosen: ?usize = null;
        const sp_idx = indexOfSlot(m, sp.name) orelse continue;
        for (free_slots.items, 0..) |s, idx| {
            if (s.loop_live or s.size != sp.size) continue;
            var ok = true;
            for (s.occupants.items) |occ| {
                if (!m.liveSetsDisjoint(occ, sp_idx)) {
                    ok = false;
                    break;
                }
            }
            if (ok) {
                chosen = idx;
                break;
            }
        }
        if (chosen) |idx| {
            try func.var_offsets.put(sp.name, free_slots.items[idx].off);
            free_slots.items[idx].last_idx = sp.last_idx;
            try free_slots.items[idx].occupants.append(sp_idx);
            if (sp.loop_live) free_slots.items[idx].loop_live = true;
        } else {
            // Restore the original distinct offset. The legacy reuse pass
            // already collapsed offsets in `var_offsets`; without this reset
            // a non-donor would silently inherit a legacy (unsound) slot.
            try func.var_offsets.put(sp.name, sp.off);
            try free_slots.append(.{ .off = sp.off, .last_idx = sp.last_idx, .size = sp.size, .loop_live = sp.loop_live, .occupants = blk: {
                var occ = std.array_list.Managed(usize).init(allocator);
                try occ.append(sp_idx);
                break :blk occ;
            } });
        }
    }
    var min_off: i64 = 0;
    var final_it = func.var_offsets.iterator();
    while (final_it.next()) |e| min_off = @min(min_off, e.value_ptr.*);
    func.next_offset = min_off;
    try verifyPreciseSharing(func);
}

/// Apply the precise assignment only when it strictly reduces the frame.
/// `parse_value` is the known Q1 case where source-order spans beat precise
/// liveness on a huge flattened body; falling back keeps step 2 monotone
/// against the byte-identical base on every shape.
fn chooseSlotAssignment(func: *Func) !bool {
    // SEG94: seg-92's precise live sets under-approximate liveness across a
    // back edge (two slots that are not co-live in the acyclic projection
    // are redefined on successive loop iterations). The emit-time sharing
    // assertion cannot see a use that liveness missed. Keep seg-86's
    // sound loop_live frame on every loop function and count the fallback.
    if (func.mir != null and func.mir.?.back_edges != 0) {
        precise_fallback_count += 1;
        return false;
    }
    var legacy_offsets = std.StringHashMap(i64).init(func.var_offsets.allocator);
    var copy_it = func.var_offsets.iterator();
    while (copy_it.next()) |e| try legacy_offsets.put(e.key_ptr.*, e.value_ptr.*);
    const legacy_next = func.next_offset;
    const legacy_has_write_only = func.has_write_only;
    try reuseSlotsPrecise(func);
    const precise_frame = frameSize(func);
    const legacy_frame = std.mem.alignForward(i64, -legacy_next, 16);
    if (precise_frame >= legacy_frame) {
        func.var_offsets = legacy_offsets;
        func.next_offset = legacy_next;
        func.has_write_only = legacy_has_write_only;
        return false;
    }
    return true;
}

fn parseFuncs(allocator: std.mem.Allocator, source: []const u8) !std.array_list.Managed(Func) {
    var funcs = std.array_list.Managed(Func).init(allocator);
    var current: ?Func = null;
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |raw| {
        const line = stripComment(raw);
        if (line.len == 0) continue;
        if (std.mem.startsWith(u8, line, "@") and std.mem.endsWith(u8, line, ":")) {
            if (current) |f| {
                var fcopy = f;
                var oit = fcopy.var_offsets.iterator();
                while (oit.next()) |e| try fcopy.orig_offsets.put(e.key_ptr.*, e.value_ptr.*);
                try funcs.append(fcopy);
            }
            const paren = std.mem.indexOfScalar(u8, line, '(') orelse return error.BadFunctionHeader;
            var head = std.mem.trim(u8, line[1..paren], " \t");
            // Declaration-kind prefixes are not part of the symbol name
            // (ebnf_cn.md:20-24). @extern without a trailing ':' is ignored.
            const prefixes = [_][]const u8{ "export ", "ffi_wrapper ", "test ", "gpu ", "extern " };
            var exported = false;
            for (prefixes) |p| {
                if (std.mem.startsWith(u8, head, p)) {
                    exported = std.mem.eql(u8, p, "export ");
                    head = std.mem.trim(u8, head[p.len..], " \t");
                    break;
                }
            }
            var name = head;
            // Quoted test names may be preceded by modifiers (`should_panic`,
            // `ignored`), so checking only name[0] for a quote misses them and
            // leaks `should_panic "text"` straight into the GNU-as label slot.
            var needs_label = false;
            for (name) |c| {
                if (!isIdentChar(c)) {
                    needs_label = true;
                    break;
                }
            }
            if (needs_label)
                name = try declLabel(allocator, name, funcs.items.len);
            var params = std.array_list.Managed([]const u8).init(allocator);
            const close = std.mem.lastIndexOfScalar(u8, line, ')') orelse return error.BadFunctionHeader;
            const args = try splitOperandList(line[paren + 1 .. close], allocator);
            var ptr_params = std.array_list.Managed([]const u8).init(allocator);
            for (args.items) |arg| {
                var p = std.mem.trimStart(u8, arg, "&^* ");
                // A `: ptr` parameter receives a pointer value, so `store
                // p+off, v` / `load p+off` must dereference it, not write the
                // local frame slot that merely holds the pointer (卡点 A).
                const is_ptr = if (std.mem.indexOfScalar(u8, arg, ':')) |colon|
                    std.mem.eql(u8, std.mem.trim(u8, arg[colon + 1 ..], " \t"), "ptr")
                else
                    false;
                if (std.mem.indexOfScalar(u8, p, ':')) |colon| p = std.mem.trim(u8, p[0..colon], " \t");
                try params.append(p);
                if (is_ptr) try ptr_params.append(p);
            }
            current = .{
                .name = name,
                .exported = exported,
                .fallible = std.mem.endsWith(u8, std.mem.trimEnd(u8, line, ":"), "!"),
                .params = params,
                .body = std.array_list.Managed([]const u8).init(allocator),
                .var_offsets = std.StringHashMap(i64).init(allocator),
                .heap_vars = std.StringHashMap(void).init(allocator),
                .stack_vars = std.StringHashMap(void).init(allocator),
                .dyn_stack = std.StringHashMap([]const u8).init(allocator),
                .var_width = std.StringHashMap([]const u8).init(allocator),
                .var_sizes = std.StringHashMap(i64).init(allocator),
                .next_offset = 0,
                .orig_offsets = std.StringHashMap(i64).init(allocator),
            };
            for (current.?.params.items) |p| _ = try current.?.reserve(p, 8);
            for (ptr_params.items) |p| try current.?.heap_vars.put(p, {});
            continue;
        }
        if (current) |*f| {
            try f.body.append(raw);
            try collectVarNames(f, raw);
        }
    }
    if (current) |f| {
        var fcopy = f;
        var oit = fcopy.var_offsets.iterator();
        while (oit.next()) |e| try fcopy.orig_offsets.put(e.key_ptr.*, e.value_ptr.*);
        try funcs.append(fcopy);
    }
    if (opt_config.emitter_roundtrip) {
        for (funcs.items) |*f| try reuseSlots(f);
        // SEG91 step 1: MIR + precise liveness under the original emitter.
        for (funcs.items) |*f| try buildMirForFunc(f);
        // SEG91 step 2: switch slot assignment to the precise intervals only
        // when it strictly shrinks the frame; never regress a shape.
        if (use_precise_slot_assignment) {
            for (funcs.items) |*f| {
                _ = try chooseSlotAssignment(f);
            }
        }
        for (funcs.items) |*f| try tryLinearScan(f);
    }
    return funcs;
}

fn evalOperand(writer: *std.Io.Writer, func: *Func, op: Operand, reg: []const u8) !void {
    switch (op) {
        .imm => |v| try encoder.line(writer, "    movq ${d}, %{s}", .{ v, reg }),
        .float => |v| {
            const bits: u64 = @bitCast(v);
            try encoder.line(writer, "    movabsq ${d}, %rax", .{bits});
            if (!std.mem.eql(u8, reg, "rax")) try encoder.line(writer, "    movq %rax, %{s}", .{reg});
        },
        .variable => |name| {
            // `stack_alloc` slots are addresses, not scalar values. A bare
            // use (ptr_add base, bitcast, pointer arg, ...) must take the
            // frame address; loading the slot yields its last stored value
            // and dereferences it (DEF-ASM-PTRADD-STACKALLOC).
            if (func.stack_vars.contains(name))
                try encoder.line(writer, "    leaq {d}(%rbp), %{s}", .{ func.slotOffset(name), reg })
            else
                try encoder.line(writer, "    movq {d}(%rbp), %{s}", .{ func.slotOffset(name), reg });
        },
        .addr => |name| {
            const n = plainName(name);
            if (func.dyn_stack.contains(n) or func.heap_vars.contains(n)) {
                // A pointer-valued slot (alloc/ptr_add/borrow/raw_cast/dyn
                // stack_alloc) holds the address itself. borrow = value copy
                // (interpreter_execfunction.zig .borrow: coerce(readValue,.ptr)),
                // so &p must yield p's value, not the frame slot address.
                try encoder.line(writer, "    movq {d}(%rbp), %{s}", .{ func.slotOffset(n), reg });
            } else if (func.var_offsets.contains(n))
                try encoder.line(writer, "    leaq {d}(%rbp), %{s}", .{ func.slotOffset(n), reg })
            else
                try encoder.line(writer, "    leaq {s}(%rip), %{s}", .{ n, reg });
        },
        .slot => |s| {
            if (s.off == 0)
                try encoder.line(writer, "    leaq {d}(%rbp), %{s}", .{ func.slotOffset(s.name), reg })
            else
                try encoder.line(writer, "    leaq {d}(%rbp), %{s}", .{ func.slotOffset(s.name) + s.off, reg });
        },
    }
}

fn storeReg(writer: *std.Io.Writer, mem: []const u8, size: []const u8) !void {
    if (std.mem.eql(u8, size, "i8") or std.mem.eql(u8, size, "u8") or std.mem.eql(u8, size, "i1"))
        try encoder.line(writer, "    movb %al, {s}", .{mem})
    else if (std.mem.eql(u8, size, "i16") or std.mem.eql(u8, size, "u16"))
        try encoder.line(writer, "    movw %ax, {s}", .{mem})
    else if (std.mem.eql(u8, size, "i32") or std.mem.eql(u8, size, "u32") or std.mem.eql(u8, size, "f32"))
        try encoder.line(writer, "    movl %eax, {s}", .{mem})
    else
        // i64/u64/f64/ptr/blob_handle are 8-byte slots; v128 belongs to the
        // SIMD hard blocker (GAPS_T4.md E).
        try encoder.line(writer, "    movq %rax, {s}", .{mem});
}

/// Resolve a `slot+off` target to an x86 memory operand. Variables produced
/// by `alloc`/`ptr_add` hold pointers: their offsets must be applied to the
/// pointer value, not to the stack frame slot holding that pointer.
fn targetMem(writer: *std.Io.Writer, func: *Func, target: Operand) ![]const u8 {
    const name: []const u8 = switch (target) {
        .slot => |s| s.name,
        .variable => |n| n,
        else => return error.BadStore,
    };
    const off: i64 = switch (target) {
        .slot => |s| s.off,
        else => 0,
    };
    const slot = func.slotOffset(name);
    if (func.heap_vars.contains(name)) {
        try encoder.line(writer, "    movq {d}(%rbp), %r10", .{slot});
        if (off != 0) try encoder.line(writer, "    addq ${d}, %r10", .{off});
        return "(%r10)";
    }
    return try std.fmt.allocPrint(func.var_offsets.allocator, "{d}(%rbp)", .{slot + off});
}

fn recordWidth(func: *Func, line: []const u8) !void {
    const eq = std.mem.indexOfScalar(u8, line, '=') orelse return;
    const dest = firstWord(std.mem.trim(u8, line[0..eq], " \t"));
    if (dest.len == 0 or !isIdentChar(dest[0])) return;
    const rhs = std.mem.trim(u8, line[eq + 1 ..], " \t");
    const as_idx = std.mem.indexOf(u8, rhs, " as ") orelse return;
    const width = firstWord(std.mem.trim(u8, rhs[as_idx + 4 ..], " \t"));
    if (width.len != 0) try func.var_width.put(dest, width);
}

fn operandWidth(func: *Func, text: []const u8) []const u8 {
    const tok = std.mem.trim(u8, text, " \t");
    return func.var_width.get(tok) orelse "i64";
}

fn emitExtend(writer: *std.Io.Writer, func: *Func, dest: []const u8, operand: []const u8, signed: bool) !void {
    try evalOperand(writer, func, parseOperand(operand), "rax");
    const width = operandWidth(func, operand);
    if (signed) {
        if (std.mem.eql(u8, width, "i8") or std.mem.eql(u8, width, "u8"))
            try writer.writeAll("    movsbq %al, %rax\n")
        else if (std.mem.eql(u8, width, "i16") or std.mem.eql(u8, width, "u16"))
            try writer.writeAll("    movswq %ax, %rax\n")
        else if (std.mem.eql(u8, width, "i32") or std.mem.eql(u8, width, "u32"))
            try writer.writeAll("    movslq %eax, %rax\n");
    } else {
        if (std.mem.eql(u8, width, "i8") or std.mem.eql(u8, width, "u8"))
            try writer.writeAll("    movzbl %al, %eax\n")
        else if (std.mem.eql(u8, width, "i16") or std.mem.eql(u8, width, "u16"))
            try writer.writeAll("    movzwl %ax, %eax\n")
        else if (std.mem.eql(u8, width, "i32") or std.mem.eql(u8, width, "u32"))
            try writer.writeAll("    movl %eax, %eax\n");
    }
    try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
}

fn evalFloatOperand(writer: *std.Io.Writer, func: *Func, op: Operand, reg: []const u8) !void {
    switch (op) {
        .float => |value| {
            const bits: u64 = @bitCast(value);
            try encoder.line(writer, "    movabsq ${d}, %rax", .{bits});
            try encoder.line(writer, "    movq %rax, %{s}", .{reg});
        },
        .variable => |name| try encoder.line(writer, "    movq {d}(%rbp), %{s}", .{ func.slotOffset(name), reg }),
        else => return error.BadFloatOperand,
    }
}

fn emitFloatBinary(writer: *std.Io.Writer, func: *Func, dest: []const u8, op_name: []const u8, args: []const []const u8) !void {
    try evalFloatOperand(writer, func, parseOperand(args[0]), "xmm0");
    try evalFloatOperand(writer, func, parseOperand(args[1]), "xmm1");
    if (std.mem.eql(u8, op_name, "fadd"))
        try writer.writeAll("    addsd %xmm1, %xmm0\n")
    else if (std.mem.eql(u8, op_name, "fsub"))
        try writer.writeAll("    subsd %xmm1, %xmm0\n")
    else if (std.mem.eql(u8, op_name, "fmul"))
        try writer.writeAll("    mulsd %xmm1, %xmm0\n")
    else if (std.mem.eql(u8, op_name, "fdiv"))
        try writer.writeAll("    divsd %xmm1, %xmm0\n")
    else if (std.mem.startsWith(u8, op_name, "fcmp_")) {
        try writer.writeAll("    ucomisd %xmm1, %xmm0\n");
        const set = if (std.mem.eql(u8, op_name, "fcmp_eq")) "sete" else if (std.mem.eql(u8, op_name, "fcmp_ne")) "setne" else if (std.mem.eql(u8, op_name, "fcmp_lt")) "setb" else if (std.mem.eql(u8, op_name, "fcmp_gt")) "seta" else if (std.mem.eql(u8, op_name, "fcmp_le")) "setbe" else "setae";
        try encoder.line(writer, "    {s} %al", .{set});
        try writer.writeAll("    movzbq %al, %rax\n");
        try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
        return;
    } else return error.UnsupportedOp;
    try encoder.line(writer, "    movq %xmm0, {d}(%rbp)", .{func.slotOffset(dest)});
}

fn emitUnaryKind(writer: *std.Io.Writer, func: *Func, dest: []const u8, kind: []const u8, operand: []const u8, target: []const u8) !void {
    // f32 bitcasts reinterpret the 32-bit pattern and keep the SA f64
    // register shape by widening; the reverse narrows before extracting.
    if (std.mem.eql(u8, kind, "bitcast") and std.mem.eql(u8, target, "f32")) {
        try evalOperand(writer, func, parseOperand(operand), "rax");
        try writer.writeAll("    movd %eax, %xmm0\n    cvtss2sd %xmm0, %xmm0\n");
        try encoder.line(writer, "    movq %xmm0, {d}(%rbp)", .{func.slotOffset(dest)});
        return;
    }
    if (std.mem.eql(u8, kind, "bitcast") and
        (std.mem.eql(u8, target, "i32") or std.mem.eql(u8, target, "u32")))
    {
        const source_width = operandWidth(func, operand);
        if (source_width.len == 0 or source_width[0] != 'f') {
            try evalOperand(writer, func, parseOperand(operand), "rax");
            try writer.writeAll(if (std.mem.eql(u8, target, "u32")) "    movl %eax, %eax\n" else "    movslq %eax, %rax\n");
            try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
            return;
        }
        try evalFloatOperand(writer, func, parseOperand(operand), "xmm0");
        try writer.writeAll("    cvtsd2ss %xmm0, %xmm0\n    movd %xmm0, %eax\n");
        try writer.writeAll(if (std.mem.eql(u8, target, "u32")) "    movl %eax, %eax\n" else "    movslq %eax, %rax\n");
        try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
        return;
    }
    try evalOperand(writer, func, parseOperand(operand), "rax");
    if (std.mem.eql(u8, kind, "trunc")) {
        if (std.mem.eql(u8, target, "i8"))
            try writer.writeAll("    movsbq %al, %rax\n")
        else if (std.mem.eql(u8, target, "u8"))
            try writer.writeAll("    movzbl %al, %eax\n")
        else if (std.mem.eql(u8, target, "i16"))
            try writer.writeAll("    movswq %ax, %rax\n")
        else if (std.mem.eql(u8, target, "u16"))
            try writer.writeAll("    movzwl %ax, %eax\n")
        else if (std.mem.eql(u8, target, "i32"))
            try writer.writeAll("    movslq %eax, %rax\n")
        else if (std.mem.eql(u8, target, "u32"))
            try writer.writeAll("    movl %eax, %eax\n")
        else if (target.len == 0)
            try writer.writeAll("    movslq %eax, %rax\n");
    } else if (std.mem.eql(u8, kind, "inext"))
        try writer.writeAll("    movslq %eax, %rax\n")
    else if (std.mem.eql(u8, kind, "zext"))
        try writer.writeAll("    movl %eax, %eax\n");
    // bitcast / assume_borrow / assume_safe are bit-preserving annotations.
    try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
}

fn emitCast(writer: *std.Io.Writer, func: *Func, value_text: []const u8, size: []const u8) !void {
    try evalOperand(writer, func, parseOperand(value_text), "rax");
    if (std.mem.eql(u8, size, "i8"))
        try writer.writeAll("    movsbq %al, %rax\n")
    else if (std.mem.eql(u8, size, "u8"))
        try writer.writeAll("    movzbl %al, %eax\n")
    else if (std.mem.eql(u8, size, "i16"))
        try writer.writeAll("    movswq %ax, %rax\n")
    else if (std.mem.eql(u8, size, "u16"))
        try writer.writeAll("    movzwl %ax, %eax\n")
    else if (std.mem.eql(u8, size, "i32"))
        try writer.writeAll("    movslq %eax, %rax\n")
    else if (std.mem.eql(u8, size, "u32"))
        try writer.writeAll("    movl %eax, %eax\n");
}

/// Narrow signed loads sign-extend into the SA i64 register shape; narrow
/// unsigned loads zero-extend. Both land in %rax.
fn loadReg(writer: *std.Io.Writer, mem: []const u8, size: []const u8) !void {
    if (std.mem.eql(u8, size, "i8"))
        try encoder.line(writer, "    movsbq {s}, %rax", .{mem})
    else if (std.mem.eql(u8, size, "u8") or std.mem.eql(u8, size, "i1"))
        try encoder.line(writer, "    movzbl {s}, %eax", .{mem})
    else if (std.mem.eql(u8, size, "i16"))
        try encoder.line(writer, "    movswq {s}, %rax", .{mem})
    else if (std.mem.eql(u8, size, "u16"))
        try encoder.line(writer, "    movzwq {s}, %rax", .{mem})
    else if (std.mem.eql(u8, size, "i32"))
        try encoder.line(writer, "    movslq {s}, %rax", .{mem})
    else if (std.mem.eql(u8, size, "u32") or std.mem.eql(u8, size, "f32"))
        try encoder.line(writer, "    movl {s}, %eax", .{mem})
    else
        try encoder.line(writer, "    movq {s}, %rax", .{mem});
}

fn operandsUnsigned(func: *Func, args: []const []const u8) bool {
    for (args) |arg| {
        const width = operandWidth(func, arg);
        if (width.len > 0 and width[0] == 'u') return true;
    }
    return false;
}

fn storeResult(writer: *std.Io.Writer, func: *Func, dest: []const u8) !void {
    try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
}

fn immOf(op: Operand) ?i64 {
    return switch (op) {
        .imm => |v| v,
        else => null,
    };
}

fn isOp(name: []const u8, comptime candidates: []const []const u8) bool {
    inline for (candidates) |c| {
        if (std.mem.eql(u8, name, c)) return true;
    }
    return false;
}

/// log2 of a positive i64 power of two, or null. 2^0 is excluded: multiplying
/// by one is left alone so the two-fold path stays byte-identical there.
fn pow2Shift(v: i64) ?u6 {
    if (v <= 0) return null;
    const u: u64 = @intCast(v);
    if ((u & (u -% 1)) != 0) return null;
    var n: u6 = 0;
    var cur = u;
    while (cur > 1) : (n += 1) cur >>= 1;
    if (n == 0) return null;
    return n;
}

fn shiftMnemonic(func: *Func, op_name: []const u8, args: []const []const u8) ?[]const u8 {
    if (std.mem.eql(u8, op_name, "shl")) return "shlq";
    if (std.mem.eql(u8, op_name, "lshr")) return "shrq";
    if (std.mem.eql(u8, op_name, "ashr")) return "sarq";
    if (std.mem.eql(u8, op_name, "shr")) return if (operandsUnsigned(func, args)) "shrq" else "sarq";
    return null;
}

/// Fold a literal-only binary/unary operation into one immediate move.
/// Division/remainder are intentionally NOT folded: the emitted idiv traps on
/// divide-by-zero / overflow and folding would erase that trap.
fn foldConstBinary(writer: *std.Io.Writer, func: *Func, dest: []const u8, op_name: []const u8, args: []const []const u8) !bool {
    if (args.len == 1) {
        const a = immOf(parseOperand(args[0])) orelse return false;
        const r: i64 = if (std.mem.eql(u8, op_name, "neg")) -%a else if (std.mem.eql(u8, op_name, "not")) ~a else return false;
        try encoder.line(writer, "    movq ${d}, %rax", .{r});
        try storeResult(writer, func, dest);
        return true;
    }
    if (args.len < 2) return false;
    const op0 = parseOperand(args[0]);
    const op1 = parseOperand(args[1]);
    const a = immOf(op0) orelse return false;
    const b = immOf(op1) orelse return false;

    var result: ?i64 = null;
    if (std.mem.eql(u8, op_name, "add")) result = a +% b else if (std.mem.eql(u8, op_name, "sub")) result = a -% b else if (std.mem.eql(u8, op_name, "mul")) result = a *% b else if (std.mem.eql(u8, op_name, "and")) result = a & b else if (std.mem.eql(u8, op_name, "or")) result = a | b else if (std.mem.eql(u8, op_name, "xor")) result = a ^ b;
    if (result == null) {
        // Shifts: hardware masks the count to 6 bits.
        const n: u6 = @intCast(b & 63);
        if (std.mem.eql(u8, op_name, "shl")) {
            result = @as(i64, @bitCast(@as(u64, @bitCast(a)) << n));
        } else if (std.mem.eql(u8, op_name, "lshr") or (std.mem.eql(u8, op_name, "shr") and operandsUnsigned(func, args))) {
            result = @as(i64, @bitCast(@as(u64, @bitCast(a)) >> n));
        } else if (std.mem.eql(u8, op_name, "ashr") or std.mem.eql(u8, op_name, "shr")) {
            result = a >> n;
        } else {
            // Comparisons: `cmpq %rcx, %rax; setcc %al; movzbq %al, %rax`
            // yields 0/1. With literal operands operandWidth is i64, so
            // operandsUnsigned() is false and the signed setcc is selected.
            if (operandsUnsigned(func, args)) return false;
            const ua: u64 = @bitCast(a);
            const ub: u64 = @bitCast(b);
            const cond: ?bool = if (std.mem.eql(u8, op_name, "eq")) a == b else if (std.mem.eql(u8, op_name, "ne")) a != b else if (std.mem.eql(u8, op_name, "slt") or std.mem.eql(u8, op_name, "lt")) a < b else if (std.mem.eql(u8, op_name, "sle") or std.mem.eql(u8, op_name, "le")) a <= b else if (std.mem.eql(u8, op_name, "sgt") or std.mem.eql(u8, op_name, "gt")) a > b else if (std.mem.eql(u8, op_name, "sge") or std.mem.eql(u8, op_name, "ge")) a >= b else if (std.mem.eql(u8, op_name, "ult")) ua < ub else if (std.mem.eql(u8, op_name, "ule")) ua <= ub else if (std.mem.eql(u8, op_name, "ugt")) ua > ub else if (std.mem.eql(u8, op_name, "uge")) ua >= ub else null;
            if (cond == null) return false;
            result = if (cond.?) @as(i64, 1) else @as(i64, 0);
        }
    }
    try encoder.line(writer, "    movq ${d}, %rax", .{result.?});
    try storeResult(writer, func, dest);
    return true;
}

/// Propagate a literal operand directly into an ALU instruction instead of
/// first materializing it in %rcx. Only immediate forms the assembler can
/// encode (imm32 for ALU, imm8 for shifts) are used.
fn foldImmOperand(writer: *std.Io.Writer, func: *Func, dest: []const u8, op_name: []const u8, args: []const []const u8) !bool {
    if (args.len < 2) return false;

    // SEG94: identity selection. SLA emits these constantly (e.g. `x = add
    // zero, 0`); materialising the identity operand in %rcx is pure noise.
    if (immOf(parseOperand(args[1]))) |b| {
        const identity = (std.mem.eql(u8, op_name, "add") or
            std.mem.eql(u8, op_name, "or") or std.mem.eql(u8, op_name, "sub")) and b == 0 or
            (std.mem.eql(u8, op_name, "mul") and b == 1) or
            (std.mem.eql(u8, op_name, "and") and b == -1);
        if (identity) {
            try evalOperand(writer, func, parseOperand(args[0]), "rax");
            try storeResult(writer, func, dest);
            return true;
        }
        if (std.mem.eql(u8, op_name, "mul") and b == 0) {
            try writer.writeAll("    xorq %rax, %rax\n");
            try storeResult(writer, func, dest);
            return true;
        }
    }

    // SEG94: mul-by-small-constant -> one VEX-free LEA. K-1 must fit the
    // x86 scale field {1,2,4,8}; K=2 is already a shift under `mul`.
    if (std.mem.eql(u8, op_name, "mul")) {
        if (immOf(parseOperand(args[1]))) |b| {
            if (b == 3 or b == 5 or b == 9) {
                const scale: u8 = @intCast(b - 1);
                try evalOperand(writer, func, parseOperand(args[0]), "rax");
                try encoder.line(writer, "    leaq (%rax,%rax,{d}), %rax", .{scale});
                try storeResult(writer, func, dest);
                return true;
            }
        }
    }
    const op0 = parseOperand(args[0]);
    const op1 = parseOperand(args[1]);
    if (immOf(op0) != null and immOf(op1) != null) return false; // both-fold path

    // `mul` by a positive power of two -> left shift (low 64 bits agree).
    if (std.mem.eql(u8, op_name, "mul")) {
        if (immOf(op1)) |b| {
            if (pow2Shift(b)) |n| {
                try evalOperand(writer, func, op0, "rax");
                try encoder.line(writer, "    shlq ${d}, %rax", .{n});
                try storeResult(writer, func, dest);
                return true;
            }
        }
        if (immOf(op0)) |a| {
            if (pow2Shift(a)) |n| {
                try evalOperand(writer, func, op1, "rcx");
                try encoder.line(writer, "    shlq ${d}, %rcx", .{n});
                try writer.writeAll("    movq %rcx, %rax\n");
                try storeResult(writer, func, dest);
                return true;
            }
        }
        return false;
    }

    const b = immOf(op1) orelse return false;
    if (isOp(op_name, &.{ "add", "sub", "and", "or", "xor" })) {
        if (b < -2147483648 or b > 2147483647) return false;
        try evalOperand(writer, func, op0, "rax");
        try encoder.line(writer, "    {s}q ${d}, %rax", .{ op_name, b });
        try storeResult(writer, func, dest);
        return true;
    }
    if (shiftMnemonic(func, op_name, args)) |mnem| {
        // `shr` on a u32-typed value has a trailing zero-extension in the
        // original emission; leave that path untouched.
        if (std.mem.eql(u8, op_name, "shr") and operandsUnsigned(func, args)) {
            const w = operandWidth(func, args[0]);
            if (std.mem.eql(u8, w, "i32") or std.mem.eql(u8, w, "u32")) return false;
        }
        const n: u6 = @intCast(b & 63);
        try evalOperand(writer, func, op0, "rax");
        try encoder.line(writer, "    {s} ${d}, %rax", .{ mnem, n });
        try storeResult(writer, func, dest);
        return true;
    }
    return false;
}

fn emitBinary(writer: *std.Io.Writer, func: *Func, dest: []const u8, op_name: []const u8, args: []const []const u8) !void {
    if (opt_config.const_fold) {
        if (try foldConstBinary(writer, func, dest, op_name, args)) return;
        if (try foldImmOperand(writer, func, dest, op_name, args)) return;
    }
    try evalOperand(writer, func, parseOperand(args[0]), "rax");
    if (std.mem.eql(u8, op_name, "neg")) {
        try writer.writeAll("    negq %rax\n");
    } else if (std.mem.eql(u8, op_name, "not")) {
        try writer.writeAll("    notq %rax\n");
    } else if (args.len >= 2) {
        try evalOperand(writer, func, parseOperand(args[1]), "rcx");
        if (std.mem.eql(u8, op_name, "add"))
            try writer.writeAll("    addq %rcx, %rax\n")
        else if (std.mem.eql(u8, op_name, "sub"))
            try writer.writeAll("    subq %rcx, %rax\n")
        else if (std.mem.eql(u8, op_name, "mul"))
            try writer.writeAll("    imulq %rcx, %rax\n")
        else if (std.mem.eql(u8, op_name, "and"))
            try writer.writeAll("    andq %rcx, %rax\n")
        else if (std.mem.eql(u8, op_name, "or"))
            try writer.writeAll("    orq %rcx, %rax\n")
        else if (std.mem.eql(u8, op_name, "xor"))
            try writer.writeAll("    xorq %rcx, %rax\n")
        else if (std.mem.eql(u8, op_name, "sdiv") or std.mem.eql(u8, op_name, "div")) {
            try writer.writeAll("    cqto\n    idivq %rcx\n");
        } else if (std.mem.eql(u8, op_name, "srem") or std.mem.eql(u8, op_name, "rem")) {
            if (std.mem.eql(u8, op_name, "rem") and operandsUnsigned(func, args))
                try writer.writeAll("    xorq %rdx, %rdx\n    divq %rcx\n    movq %rdx, %rax\n")
            else
                try writer.writeAll("    cqto\n    idivq %rcx\n    movq %rdx, %rax\n");
        } else if (std.mem.eql(u8, op_name, "udiv")) {
            try writer.writeAll("    xorq %rdx, %rdx\n    divq %rcx\n");
        } else if (std.mem.eql(u8, op_name, "urem")) {
            try writer.writeAll("    xorq %rdx, %rdx\n    divq %rcx\n    movq %rdx, %rax\n");
        } else if (std.mem.eql(u8, op_name, "shl")) {
            try writer.writeAll("    shlq %cl, %rax\n");
        } else if (std.mem.eql(u8, op_name, "lshr") or std.mem.eql(u8, op_name, "shr")) {
            if (std.mem.eql(u8, op_name, "shr") and !operandsUnsigned(func, args))
                try writer.writeAll("    sarq %cl, %rax\n")
            else {
                try writer.writeAll("    shrq %cl, %rax\n");
                if (args.len > 0) {
                    const w = operandWidth(func, args[0]);
                    if (std.mem.eql(u8, w, "i32") or std.mem.eql(u8, w, "u32"))
                        try writer.writeAll("    movl %eax, %eax\n");
                }
            }
        } else if (std.mem.eql(u8, op_name, "ashr")) {
            try writer.writeAll("    sarq %cl, %rax\n");
        } else if (std.mem.eql(u8, op_name, "eq") or std.mem.eql(u8, op_name, "ne") or
            std.mem.eql(u8, op_name, "slt") or std.mem.eql(u8, op_name, "sle") or
            std.mem.eql(u8, op_name, "sgt") or std.mem.eql(u8, op_name, "sge") or
            std.mem.eql(u8, op_name, "ult") or std.mem.eql(u8, op_name, "ule") or
            std.mem.eql(u8, op_name, "ugt") or std.mem.eql(u8, op_name, "uge") or
            std.mem.eql(u8, op_name, "gt") or std.mem.eql(u8, op_name, "lt") or
            std.mem.eql(u8, op_name, "ge") or std.mem.eql(u8, op_name, "le"))
        {
            const unsigned = operandsUnsigned(func, args);
            const set = if (std.mem.eql(u8, op_name, "eq")) "sete" else if (std.mem.eql(u8, op_name, "ne")) "setne" else if (std.mem.eql(u8, op_name, "slt")) "setl" else if (std.mem.eql(u8, op_name, "sle")) "setle" else if (std.mem.eql(u8, op_name, "sgt")) "setg" else if (std.mem.eql(u8, op_name, "sge")) "setge" else if (std.mem.eql(u8, op_name, "ult")) "setb" else if (std.mem.eql(u8, op_name, "ule")) "setbe" else if (std.mem.eql(u8, op_name, "ugt")) "seta" else if (std.mem.eql(u8, op_name, "uge")) "setae" else if (std.mem.eql(u8, op_name, "gt")) (if (unsigned) "seta" else "setg") else if (std.mem.eql(u8, op_name, "lt")) (if (unsigned) "setb" else "setl") else if (std.mem.eql(u8, op_name, "ge")) (if (unsigned) "setae" else "setge") else (if (unsigned) "setbe" else "setle");
            try writer.writeAll("    cmpq %rcx, %rax\n");
            try encoder.line(writer, "    {s} %al", .{set});
            try writer.writeAll("    movzbq %al, %rax\n");
        } else {
            std.debug.print("unsupported op: {s}\n", .{op_name});
            return error.UnsupportedOp;
        }
    } else {
        std.debug.print("unary op unsupported: {s}\n", .{op_name});
        return error.UnsupportedOp;
    }
    try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
}

/// SysV AMD64: integer arguments 7+ travel on the stack, pushed right-to-left
/// so the 7th lands at (%rsp) at the call site. Keep 16-byte alignment with an
/// extra slot when the count is odd. Returns the byte count to pop afterwards.
fn emitStackArgs(writer: *std.Io.Writer, func: *Func, args: anytype) !usize {
    const count = args.items.len;
    if (count <= 6) return 0;
    const n = count - 6;
    const pad: usize = if (n % 2 == 1) 8 else 0;
    if (pad != 0) try writer.writeAll("    subq $8, %rsp\n");
    var i = count;
    while (i > 6) {
        i -= 1;
        try evalOperand(writer, func, parseOperand(args.items[i]), "rax");
        try writer.writeAll("    pushq %rax\n");
    }
    return n * 8 + pad;
}

/// Runtime callees known to return a heap pointer (`-> ^ptr` in sa_std).
/// A `dest = call @foo(...)` to one of these must join `heap_vars`, or a
/// later `dest+field` resolves as a stack slot instead of a dereference
/// (t100k vec_0_2: `v = call @sa_vec_new()` then `v+Vec_len` read the
/// pointer slot itself as the length and a push overwrote the data
/// pointer). The table is generated from sa_std `@export ... -> ^ptr`;
/// the suffix fallback covers constructors added after this list.
const ptr_returning_calls = [_][]const u8{
    "sa_binary_heap_into_sorted_vec",
    "sa_binary_heap_into_vec",
    "sa_binary_heap_new",
    "sa_binary_heap_with_capacity",
    "sa_btree_map_iter_mut_ptrs_vec",
    "sa_btree_map_iter_vec",
    "sa_btree_map_keys_set",
    "sa_btree_map_keys_vec",
    "sa_btree_map_new",
    "sa_btree_map_range",
    "sa_btree_map_range_mut_ptrs_vec",
    "sa_btree_map_split_off",
    "sa_btree_map_value_mut_ptrs_vec",
    "sa_btree_map_values_vec",
    "sa_btree_map_values_word_vec",
    "sa_btree_set_difference",
    "sa_btree_set_intersection",
    "sa_btree_set_iter_vec",
    "sa_btree_set_new",
    "sa_btree_set_range",
    "sa_btree_set_split_off",
    "sa_btree_set_symmetric_difference",
    "sa_btree_set_union",
    // sa_std/fmt/fmt.sai declares `-> &ptr`; without this the owned
    // buffer pointer is treated as a plain u64, so `&buf` for a later
    // sa_print_bytes passes the frame slot address instead of the bytes.
    "sa_fmt_buffer_data",
    "sa_growvec_extend_from_slice",
    "sa_growvec_new",
    "sa_growvec_push",
    "sa_map_iter_mut_ptrs_vec",
    "sa_map_iter_vec",
    "sa_map_keys_vec",
    "sa_map_new",
    "sa_map_value_mut_ptrs_vec",
    "sa_map_values_vec",
    "sa_map_with_capacity",
    "sa_map_with_capacity_seed",
    "sa_map_with_seed",
    "sa_set_difference",
    "sa_set_intersection",
    "sa_set_new",
    "sa_set_symmetric_difference",
    "sa_set_union",
    "sa_set_with_capacity",
    // sa_std/http/request/multipart.sai declares `-> &ptr` too; without it
    // `&bdata` for the re-parse passes the frame slot address, not the bytes.
    "sa_std_multipart_buffer_data",
    "sa_vec_append",
    "sa_vec_deque_new",
    "sa_vec_deque_with_capacity",
    "sa_vec_extend",
    "sa_vec_extend_from_slice",
    "sa_vec_extend_vec",
    "sa_vec_new",
    "sa_vec_push",
    "sa_vec_push_borrow_ret",
    "sa_vec_push_unchecked",
    "sa_vec_reserve",
    "sa_vec_reserve_grow",
    "sa_vec_resize",
    "sa_vec_shrink_to",
    "sa_vec_shrink_to_fit",
    "sa_vec_try_split_off",
    "sa_vec_with_capacity",
    "sa_vec_with_capacity_nozero",
};

fn returnsPtr(callee: []const u8) bool {
    for (ptr_returning_calls) |f| {
        if (std.mem.eql(u8, f, callee)) return true;
    }
    // Constructor family: *_new / *_clone / *_with_capacity and
    // *_into_vec / *_keys_vec / *_values_vec return fresh heap handles.
    if (std.mem.endsWith(u8, callee, "_new")) return true;
    if (std.mem.endsWith(u8, callee, "_clone")) return true;
    if (std.mem.indexOf(u8, callee, "_with_capacity") != null) return true;
    if (std.mem.endsWith(u8, callee, "_into_vec")) return true;
    if (std.mem.endsWith(u8, callee, "_keys_vec")) return true;
    if (std.mem.endsWith(u8, callee, "_values_vec")) return true;
    if (std.mem.endsWith(u8, callee, "_iter_vec")) return true;
    return false;
}

fn emitCall(writer: *std.Io.Writer, func: *Func, dest: ?[]const u8, text: []const u8) !void {
    const open = std.mem.indexOfScalar(u8, text, '(') orelse return error.BadCall;
    const close = std.mem.lastIndexOfScalar(u8, text, ')') orelse return error.BadCall;
    const callee = std.mem.trim(u8, text[0..open], " \t@");
    const args = try splitOperandList(text[open + 1 .. close], func.var_offsets.allocator);
    if (std.mem.eql(u8, callee, "sa_print_i64")) {
        if (args.items.len == 0) return error.BadCall;
        try evalOperand(writer, func, parseOperand(args.items[0]), "rdi");
        try writer.writeAll("    call __sa_print_i64\n");
        return;
    }
    if (std.mem.eql(u8, callee, "sa_print_bytes")) {
        if (args.items.len == 0) return error.BadCall;
        try evalOperand(writer, func, parseOperand(args.items[0]), "rsi");
        if (args.items.len > 1) try evalOperand(writer, func, parseOperand(args.items[1]), "rdx") else try writer.writeAll("    movq $0, %rdx\n");
        try writer.writeAll("    movq $1, %rdi\n    movq $1, %rax\n    syscall\n");
        return;
    }
    if (std.mem.eql(u8, callee, "sa_mem_free")) {
        // The asm backend lowers `alloc` to a bump allocation from the
        // 64 KiB __sa_heap (no reclamation); freeing is a no-op. Emitting
        // a real call would hand a bump pointer to libc free, which
        // aborts with "free(): invalid pointer". (t100k: rec_0_1 freed
        // its bump record.)
        return;
    }
    const argregs = [_][]const u8{ "rdi", "rsi", "rdx", "rcx", "r8", "r9" };
    const cleanup = try emitStackArgs(writer, func, args);
    for (args.items[0..@min(args.items.len, argregs.len)], 0..) |arg, i| {
        try evalOperand(writer, func, parseOperand(arg), argregs[i]);
    }
    try encoder.line(writer, "    call {s}", .{plainName(callee)});
    if (cleanup != 0) try encoder.line(writer, "    addq ${d}, %rsp", .{cleanup});
    if (dest) |name| {
        try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(name)});
        // A call returning a heap pointer yields a pointer value: later
        // `name+off` accesses must dereference it, not index the frame slot.
        if (returnsPtr(callee)) try func.heap_vars.put(name, {});
    }
}

fn emitIndirectCall(writer: *std.Io.Writer, func: *Func, dest: ?[]const u8, text: []const u8) !void {
    const open = std.mem.indexOfScalar(u8, text, '(') orelse return error.BadCall;
    const close = std.mem.lastIndexOfScalar(u8, text, ')') orelse return error.BadCall;
    const callee = std.mem.trim(u8, text[0..open], " \t");
    const args = try splitOperandList(text[open + 1 .. close], func.var_offsets.allocator);
    const argregs = [_][]const u8{ "rdi", "rsi", "rdx", "rcx", "r8", "r9" };
    const cleanup = try emitStackArgs(writer, func, args);
    for (args.items[0..@min(args.items.len, argregs.len)], 0..) |arg, i| {
        try evalOperand(writer, func, parseOperand(arg), argregs[i]);
    }
    // Resolve the target last: stack-arg evaluation may use %r10 itself.
    try evalOperand(writer, func, parseOperand(callee), "r10");
    try writer.writeAll("    call *%r10\n");
    if (cleanup != 0) try encoder.line(writer, "    addq ${d}, %rsp", .{cleanup});
    if (dest) |name| try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(name)});
}

/// SEG70 (emitter proper): drop stores to frame slots that are never read
/// anywhere in the function. This is the store half of the round-trip; the
/// load half is handled by the seg-57 peephole. Deciding here (on the emitted
/// GNU-as text, but scoped to one function and with the emitter's knowledge of
/// `N(%rbp)` addressing) is safe because:
///   * any `leaq N(%rbp)` / `cmpq ..., N(%rbp)` / load counts as a read, so an
///     address-taken or aliased slot is never classified dead;
///   * a store is only dropped when its whole line has exactly one memory
///     operand and that operand is the store destination;
///   * liveness is function-wide, so a loop back edge that reads the slot
///     keeps it alive.
fn deadStoreOffset(operand: []const u8) ?[]const u8 {
    const open = std.mem.indexOfScalar(u8, operand, '(') orelse return null;
    if (!std.mem.eql(u8, std.mem.trim(u8, operand[open..], " \t"), "(%rbp)")) return null;
    const num = std.mem.trim(u8, operand[0..open], " \t");
    return if (num.len == 0) "0" else num;
}

fn isMovStoreMnemonic(mnem: []const u8) bool {
    return std.mem.eql(u8, mnem, "movq") or std.mem.eql(u8, mnem, "movb") or
        std.mem.eql(u8, mnem, "movl") or std.mem.eql(u8, mnem, "movw");
}

fn dropDeadStores(allocator: std.mem.Allocator, writer: *std.Io.Writer, text: []const u8, func: *const Func) !void {
    const has_write_only = func.has_write_only;
    // SEG94: orphan stores from MIR. A slot the precise liveness never
    // marks live is unread; its store can be dropped even when some other
    // frame address is taken (that alias cannot name a provably-unread
    // slot because `&v` would have pinned it in the MIR).
    var mir_dead = std.StringHashMap(void).init(allocator);
    defer mir_dead.deinit();
    if (func.mir) |*m| {
        // Same back-edge soundness gate as slot assignment: MIR liveness
        // under-approximates on loops, so an "unread" slot may be read on a
        // later iteration. Loop functions keep the legacy drop rule.
        if (m.back_edges == 0) {
            for (m.slots, 0..) |name, i| {
                if (!m.isNeverRead(i) or m.slot_pinned[i]) continue;
                if (func.var_offsets.get(name)) |off| {
                    var buf: [32]u8 = undefined;
                    const key = std.fmt.bufPrint(&buf, "{d}", .{off}) catch continue;
                    try mir_dead.put(try allocator.dupe(u8, key), {});
                }
            }
        }
    }
    // bit 1 = read as source/address, bit 2 = written as store destination
    var mem_flags = std.StringHashMap(u8).init(allocator);
    defer mem_flags.deinit();
    // A `leaq N(%rbp), %reg` hands the frame address to a pointer that can
    // read/write neighbouring offsets (output buffers, stack arrays, `&v`).
    // Literal-offset reads cannot see those aliases, so when any frame
    // address is taken we disable dropping entirely for this function.
    var frame_address_taken = false;
    // SEG94: exact frame offsets whose address escapes via `leaq`. A slot
    // whose address escapes can be written through a pointer even when the
    // literal-offset scan sees only a store, so it is never an orphan.
    var leaked_offsets = std.StringHashMap(void).init(allocator);
    defer leaked_offsets.deinit();

    // First pass: which offsets are ever observed as a source/address?
    // Skipped for functions with no write-only variable: there is no dead
    // store to find, but the load-forwarding rules below still apply.
    var pos: usize = 0;
    if (has_write_only) {
        while (pos < text.len) {
            const nl = std.mem.indexOfScalarPos(u8, text, pos, '\n') orelse text.len;
            const line = std.mem.trimStart(u8, text[pos..nl], " \t");
            if (line.len != 0 and line[0] != '.' and line[0] != '#') {
                const sp = std.mem.indexOfAny(u8, line, " \t");
                if (sp) |s| {
                    const mnem = line[0..s];
                    if (std.mem.eql(u8, mnem, "leaq")) {
                        const a = std.mem.trim(u8, line[s..], " \t\n");
                        if (deadStoreOffset(a)) |lo| {
                            frame_address_taken = true;
                            try leaked_offsets.put(try allocator.dupe(u8, lo), {});
                        } else if (std.mem.indexOf(u8, a, "(%rbp)") != null) {
                            frame_address_taken = true;
                        }
                    }
                    const args = std.mem.trim(u8, line[s..], " \t\n");
                    var ops: [4][]const u8 = undefined;
                    var nops: usize = 0;
                    var ai = std.mem.splitScalar(u8, args, ',');
                    while (ai.next()) |raw_op| {
                        if (nops >= ops.len) break;
                        ops[nops] = std.mem.trim(u8, raw_op, " \t");
                        nops += 1;
                    }
                    if (isMovStoreMnemonic(mnem) and nops == 2) {
                        if (deadStoreOffset(ops[0])) |off| {
                            const gop = try mem_flags.getOrPut(off);
                            if (!gop.found_existing) gop.value_ptr.* = 0;
                            gop.value_ptr.* |= 1;
                        }
                        if (deadStoreOffset(ops[1])) |off| {
                            const gop = try mem_flags.getOrPut(off);
                            if (!gop.found_existing) gop.value_ptr.* = 0;
                            gop.value_ptr.* |= 2;
                        }
                    } else {
                        for (ops[0..nops]) |op| {
                            if (deadStoreOffset(op)) |off| {
                                const gop = try mem_flags.getOrPut(off);
                                if (!gop.found_existing) gop.value_ptr.* = 0;
                                gop.value_ptr.* |= 1;
                            }
                        }
                    }
                }
            }
            pos = if (nl < text.len) nl + 1 else text.len;
        }
    }
    const allow_drop = has_write_only and !frame_address_taken;
    pos = 0;

    // Second pass: drop write-only stores and apply the seg-57 store→load /
    // redundant-reload rules with one-line lookahead. We call the peephole's
    // rule parsers directly (they are the right *semantic* layer) but do it
    // inside the buffered per-function pass: a streaming writer filter costs
    // ~7% compile time on the 83 KB JSON drivers, over the 5% budget.
    var known_mem: ?[]const u8 = null;
    var held: ?[]const u8 = null;
    var rewrite: [256]u8 = undefined;
    pos = 0;
    while (pos < text.len) {
        const nl = std.mem.indexOfScalarPos(u8, text, pos, '\n') orelse text.len;
        const line = text[pos..nl];
        var drop = false;
        const t = std.mem.trimStart(u8, line, " \t");
        if (t.len != 0 and t[0] != '.' and t[0] != '#') {
            const sp = std.mem.indexOfAny(u8, t, " \t");
            if (sp) |s| {
                const mnem = t[0..s];
                const args = std.mem.trim(u8, t[s..], " \t\n");
                var ops: [4][]const u8 = undefined;
                var nops: usize = 0;
                var ai = std.mem.splitScalar(u8, args, ',');
                while (ai.next()) |raw_op| {
                    if (nops >= ops.len) break;
                    ops[nops] = std.mem.trim(u8, raw_op, " \t");
                    nops += 1;
                }
                if (isMovStoreMnemonic(mnem) and nops == 2) {
                    if (deadStoreOffset(ops[0]) == null) {
                        if (deadStoreOffset(ops[1])) |off| {
                            if (mir_dead.contains(off)) {
                                drop = true;
                            } else if (allow_drop and (mem_flags.get(off) orelse 0) == 2) drop = true;
                        }
                    }
                }
            }
        }
        if (drop) {
            pos = if (nl < text.len) nl + 1 else text.len;
            continue;
        }
        if (held) |h| {
            var forwarded = false;
            var dropped_load = false;
            if (peephole.parseMovRegToMem(h)) |st| {
                if (peephole.parseMovMemToReg(line)) |ld| {
                    if (std.mem.eql(u8, st.mem, ld.mem)) {
                        try emitHeldLine(writer, h, &known_mem);
                        try writer.writeAll("\n");
                        if (std.mem.eql(u8, st.reg, ld.reg)) {
                            dropped_load = true; // value already in that reg
                        } else {
                            held = std.fmt.bufPrint(&rewrite, "    movq {s}, {s}", .{ st.reg, ld.reg }) catch h;
                            forwarded = true;
                        }
                    }
                }
            }
            if (!forwarded and !dropped_load) {
                try emitHeldLine(writer, h, &known_mem);
                try writer.writeAll("\n");
                held = line;
            } else if (dropped_load) {
                held = null;
            }
            // forwarded: `held` already holds the rewritten current line.
        } else {
            held = line;
        }
        pos = if (nl < text.len) nl + 1 else text.len;
    }
    if (held) |h| {
        try emitHeldLine(writer, h, &known_mem);
        try writer.writeAll("\n");
    }
}

/// SEG70: one emitted line of the redundant-reload rule, shared with the
/// buffered function pass. `known_mem` names the slot whose value is live in
/// %rax. Kept conservative exactly like the seg-57 peephole: only cmpq/testq
/// preserve the fact.
fn emitHeldLine(writer: *std.Io.Writer, line: []const u8, known_mem: *?[]const u8) !void {
    // SEG94: RA markers are emitted into the buffered text but are not real
    // instructions; they must not invalidate the %rax reload fact.
    if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), "#RAOP:")) {
        try writer.writeAll(line);
        return;
    }
    if (peephole.parseMovMemToReg(line)) |ld| {
        if (std.mem.eql(u8, ld.reg, "%rax")) {
            if (known_mem.*) |m| {
                if (std.mem.eql(u8, m, ld.mem)) return;
            }
            known_mem.* = ld.mem;
            try writer.writeAll(line);
            return;
        }
    }
    if (!peephole.preservesRaxAndMem(line)) known_mem.* = null;
    try writer.writeAll(line);
}

/// SEG94 step (b): rewrite the emitted per-function stream using the
/// linear-scan assignment. `#RAOP:<pos>` markers tie emitted lines to MIR
/// ops; a slot's value moves from its frame slot into a callee-saved register
/// on definition and is written back when it stops being live. All other
/// lines pass through untouched, so no emit helper needs a register mode.
fn raSlotAtOffset(func: *const Func, off: []const u8, op_pos: ?usize, need_def: bool) ?usize {
    const m = &func.mir.?;
    var best: ?usize = null;
    for (m.slots, 0..) |name, i| {
        const r = func.ra_regs.?[i] orelse continue;
        _ = r;
        const o = func.var_offsets.get(name) orelse continue;
        var buf: [32]u8 = undefined;
        const key = std.fmt.bufPrint(&buf, "{d}", .{o}) catch continue;
        if (!std.mem.eql(u8, key, off)) continue;
        if (op_pos) |p| {
            var is_def = false;
            var is_use = false;
            for (m.ops) |op| {
                if (op.pos != p) continue;
                for (op.defs) |d| if (d == i) {
                    is_def = true;
                };
                for (op.uses) |u| if (u == i) {
                    is_use = true;
                };
            }
            if (need_def and !is_def) continue;
            if (!need_def and !is_use) continue;
        }
        best = i;
        if (need_def) break;
    }
    return best;
}

fn applyLinearScan(allocator: std.mem.Allocator, writer: *std.Io.Writer, text: []const u8, func: *Func) !void {
    const m = &func.mir.?;
    const n = m.slots.len;
    const wpb = m.words_per_block;
    const resident = try allocator.alloc(bool, n);
    defer allocator.free(resident);
    @memset(resident, false);
    var cur_op: ?usize = null;
    var pushed = false;
    var used_regs = std.mem.zeroes([lsra.REG_COUNT]bool);
    for (func.ra_regs.?) |r| {
        if (r) |ri| used_regs[ri] = true;
    }

    var pos: usize = 0;
    while (pos < text.len) {
        const nl = std.mem.indexOfScalarPos(u8, text, pos, '\n') orelse text.len;
        const line = text[pos..nl];
        pos = if (nl < text.len) nl + 1 else text.len;
        const t = std.mem.trimStart(u8, line, " \t");

        if (std.mem.startsWith(u8, t, "#RAOP:")) {
            cur_op = std.fmt.parseInt(usize, t["#RAOP:".len..], 10) catch null;
            if (cur_op) |p| {
                var oi: ?usize = null;
                for (m.ops, 0..) |op, k| {
                    if (op.pos == p) {
                        oi = k;
                        break;
                    }
                }
                if (oi) |k| {
                    const live = m.op_live[k * wpb ..][0..wpb];
                    for (0..n) |i| {
                        if (!resident[i]) continue;
                        if (mir.Mir.getBit(live, i)) continue;
                        // No future read: the step-(a) dead-store pass would
                        // have dropped this write anyway.
                        if (m.intervals[i].last < p) {
                            resident[i] = false;
                            continue;
                        }
                        const r = func.ra_regs.?[i].?;
                        const off = func.var_offsets.get(m.slots[i]) orelse continue;
                        try encoder.line(writer, "    movq %{s}, {d}(%rbp)", .{ lsra.reg_names[r], off });
                        resident[i] = false;
                    }
                    for (0..n) |i| {
                        if (!mir.Mir.getBit(live, i)) continue;
                        const r = func.ra_regs.?[i] orelse continue;
                        if (resident[i]) continue;
                        // A def at this op establishes the value; loading
                        // the stale slot would clobber it.
                        var is_def = false;
                        for (m.ops[k].defs) |d| if (d == i) {
                            is_def = true;
                        };
                        if (is_def) continue;
                        const off = func.var_offsets.get(m.slots[i]) orelse continue;
                        try encoder.line(writer, "    movq {d}(%rbp), %{s}", .{ off, lsra.reg_names[r] });
                        resident[i] = true;
                    }
                }
            }
            continue;
        }

        if (!pushed and std.mem.indexOf(u8, t, "subq $") == 0 and std.mem.indexOf(u8, t, "%rsp") != null) {
            try writer.writeAll(line);
            try writer.writeAll("\n");
            var k: usize = lsra.REG_COUNT;
            while (k > 0) {
                k -= 1;
                if (used_regs[k]) try encoder.line(writer, "    pushq %{s}", .{lsra.reg_names[k]});
            }
            pushed = true;
            continue;
        }
        if (std.mem.eql(u8, t, "leave")) {
            var k: usize = 0;
            while (k < lsra.REG_COUNT) : (k += 1) {
                if (used_regs[k]) try encoder.line(writer, "    popq %{s}", .{lsra.reg_names[k]});
            }
        }

        // Rewrite scalar slot traffic while the value is register-resident.
        if (cur_op != null) {
            if (std.mem.startsWith(u8, t, "movq %rax, -")) {
                if (std.mem.indexOf(u8, t, "(%rbp)")) |par| {
                    const offstr = t["movq %rax, ".len..par];
                    if (raSlotAtOffset(func, offstr, cur_op, true)) |i| {
                        const r = func.ra_regs.?[i].?;
                        try encoder.line(writer, "    movq %rax, %{s}", .{lsra.reg_names[r]});
                        resident[i] = true;
                        continue;
                    }
                }
            }
            if (std.mem.startsWith(u8, t, "movq -")) {
                if (std.mem.indexOf(u8, t, "(%rbp), %")) |par| {
                    const offstr = t["movq ".len..par];
                    const dst_raw = t[par + "(%rbp), ".len ..];
                    const dst = if (dst_raw.len > 0 and dst_raw[0] == '%') dst_raw[1..] else dst_raw;
                    if (raSlotAtOffset(func, offstr, cur_op, false)) |i| {
                        if (resident[i]) {
                            const r = func.ra_regs.?[i].?;
                            try encoder.line(writer, "    movq %{s}, %{s}", .{ lsra.reg_names[r], dst });
                            continue;
                        }
                    }
                }
            }
        }
        try writer.writeAll(line);
        try writer.writeAll("\n");
    }
}

fn writeWithoutMarkers(writer: *std.Io.Writer, text: []const u8) !void {
    var pos: usize = 0;
    while (pos < text.len) {
        const nl = std.mem.indexOfScalarPos(u8, text, pos, '\n') orelse text.len;
        const line = text[pos..nl];
        pos = if (nl < text.len) nl + 1 else text.len;
        if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), "#RAOP:")) continue;
        try writer.writeAll(line);
        try writer.writeAll("\n");
    }
}

fn raCountLines(text: []const u8, slot_only: bool) usize {
    var n: usize = 0;
    var pos: usize = 0;
    while (pos < text.len) {
        const nl = std.mem.indexOfScalarPos(u8, text, pos, '\n') orelse text.len;
        const line = text[pos..nl];
        pos = if (nl < text.len) nl + 1 else text.len;
        const t = std.mem.trimStart(u8, line, " \t");
        if (t.len == 0 or t[0] == '.' or t[0] == '#' or t[t.len - 1] == ':') continue;
        if (slot_only and std.mem.indexOf(u8, t, "(%rbp)") == null) continue;
        n += 1;
    }
    return n;
}

fn raIsBefore(step_a: []const u8, ra: []const u8) bool {
    const a_slots = raCountLines(step_a, true);
    const b_slots = raCountLines(ra, true);
    if (b_slots >= a_slots) return false;
    return raCountLines(ra, false) <= raCountLines(step_a, false);
}

fn emitFunction(writer: *std.Io.Writer, func: *Func) !void {
    if (!opt_config.emitter_roundtrip) {
        try emitFunctionBody(writer, func);
        return;
    }
    var aw: std.Io.Writer.Allocating = .init(func.var_offsets.allocator);
    defer aw.deinit();
    try emitFunctionBody(&aw.writer, func);
    var aw2: std.Io.Writer.Allocating = .init(func.var_offsets.allocator);
    defer aw2.deinit();
    try dropDeadStores(func.var_offsets.allocator, &aw2.writer, aw.written(), func);
    if (func.ra_active) {
        // Second emission with MIR-op markers, used only by the RA pass. The
        // step-(a) text above never sees a marker, so its peephole facts are
        // exactly the base behaviour.
        var awm: std.Io.Writer.Allocating = .init(func.var_offsets.allocator);
        defer awm.deinit();
        ra_emit_markers = true;
        defer ra_emit_markers = false;
        try emitFunctionBody(&awm.writer, func);
        var awm2: std.Io.Writer.Allocating = .init(func.var_offsets.allocator);
        defer awm2.deinit();
        try dropDeadStores(func.var_offsets.allocator, &awm2.writer, awm.written(), func);
        var aw3: std.Io.Writer.Allocating = .init(func.var_offsets.allocator);
        defer aw3.deinit();
        try applyLinearScan(func.var_offsets.allocator, &aw3.writer, awm2.written(), func);
        if (raIsBefore(aw2.written(), aw3.written())) {
            try writer.writeAll(aw3.written());
        } else {
            // SEG94: monotone fallback — never emit a register allocation
            // that is not strictly better in slot traffic and no worse in
            // total instruction count.
            lsra_fallback_count += 1;
            func.ra_active = false;
            try writeWithoutMarkers(writer, aw2.written());
        }
    } else {
        try writer.writeAll(aw2.written());
    }
}

/// SEG94: jump condition for a comparison op whose bool feeds a `br`.
/// Must be the exact inverse of the setcc selected in emitBinary.
fn branchCond(op_name: []const u8, unsigned: bool) ?[]const u8 {
    if (std.mem.eql(u8, op_name, "eq")) return "je";
    if (std.mem.eql(u8, op_name, "ne")) return "jne";
    if (std.mem.eql(u8, op_name, "slt") or std.mem.eql(u8, op_name, "lt")) return if (unsigned) "jb" else "jl";
    if (std.mem.eql(u8, op_name, "sle") or std.mem.eql(u8, op_name, "le")) return if (unsigned) "jbe" else "jle";
    if (std.mem.eql(u8, op_name, "sgt") or std.mem.eql(u8, op_name, "gt")) return if (unsigned) "ja" else "jg";
    if (std.mem.eql(u8, op_name, "sge") or std.mem.eql(u8, op_name, "ge")) return if (unsigned) "jae" else "jge";
    if (std.mem.eql(u8, op_name, "ult")) return "jb";
    if (std.mem.eql(u8, op_name, "ule")) return "jbe";
    if (std.mem.eql(u8, op_name, "ugt")) return "ja";
    if (std.mem.eql(u8, op_name, "uge")) return "jae";
    return null;
}

fn isCompareOp(op_name: []const u8) bool {
    return branchCond(op_name, false) != null;
}

/// Next non-metadata body line after `idx` (source-level lookahead).
fn nextActiveLine(func: *const Func, idx: usize) ?[]const u8 {
    var i = idx + 1;
    while (i < func.body.items.len) : (i += 1) {
        const line = stripComment(func.body.items[i]);
        if (line.len == 0 or isOwnershipMarker(line) or isMacroDecl(line)) continue;
        if (std.mem.startsWith(u8, line, "#")) continue;
        return line;
    }
    return null;
}

fn emitFunctionBody(writer: *std.Io.Writer, func: *Func) !void {
    try encoder.label(writer, func.name);
    try writer.writeAll("    pushq %rbp\n    movq %rsp, %rbp\n");
    // Callee side of the SysV 7+ argument rule: on entry the stack args are
    // at 16(%rbp), 24(%rbp), ... (8(%rbp) holds the return address).
    if (func.params.items.len > 6) {
        for (func.params.items[6..], 0..) |p, j| {
            try encoder.line(writer, "    movq {d}(%rbp), %rax", .{16 + 8 * j});
            try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(p)});
        }
    }
    const frame = std.mem.alignForward(i64, -func.next_offset, 16);
    try encoder.line(writer, "    subq ${d}, %rsp", .{frame});
    const argregs = [_][]const u8{ "rdi", "rsi", "rdx", "rcx", "r8", "r9" };
    for (func.params.items[0..@min(func.params.items.len, argregs.len)], 0..) |p, i| {
        try encoder.line(writer, "    movq %{s}, {d}(%rbp)", .{ argregs[i], func.slotOffset(p) });
    }
    // Macro-time conditionals (line_classifier.zig:525-542, docs/progress.md:107).
    // `[IF 0]` suppresses its branch through the matching `[END_IF]`; `[ELSE]`
    // flips the current level. Nested levels are ANDed.
    var cond_stack = std.array_list.Managed(bool).init(func.var_offsets.allocator);
    var skip_next = false;
    for (func.body.items, 0..) |raw, body_idx| {
        if (skip_next) {
            skip_next = false;
            continue;
        }
        const line = stripComment(raw);
        if (line.len == 0 or isOwnershipMarker(line) or isMacroDecl(line)) continue;
        if (func.ra_active and ra_emit_markers) {
            if (func.mir) |*m| {
                for (m.ops) |op| {
                    if (op.pos == body_idx) {
                        try encoder.line(writer, "#RAOP:{d}", .{op.pos});
                        break;
                    }
                }
            }
        }
        if (std.mem.startsWith(u8, line, "[IF ")) {
            const close = std.mem.lastIndexOfScalar(u8, line, ']') orelse continue;
            const cond = std.mem.trim(u8, line[4..close], " \t");
            try cond_stack.append(cond.len != 0 and !std.mem.eql(u8, cond, "0"));
            continue;
        }
        if (std.mem.eql(u8, line, "[ELSE]")) {
            if (cond_stack.items.len != 0)
                cond_stack.items[cond_stack.items.len - 1] = !cond_stack.items[cond_stack.items.len - 1];
            continue;
        }
        if (std.mem.eql(u8, line, "[END_IF]")) {
            if (cond_stack.items.len != 0) _ = cond_stack.pop();
            continue;
        }
        var suppressed = false;
        for (cond_stack.items) |active| {
            if (!active) {
                suppressed = true;
                break;
            }
        }
        if (suppressed) continue;
        if (std.mem.startsWith(u8, line, "#loc ") or std.mem.startsWith(u8, line, "#")) {
            // Preprocessor location markers / leftover #def lines: metadata only.
            continue;
        }
        if (std.mem.startsWith(u8, line, "EXPAND STR_FROM_CONST ")) {
            const args = try splitOperandList(line["EXPAND STR_FROM_CONST ".len..], func.var_offsets.allocator);
            if (args.items.len < 3) return error.BadOp;
            const dest_off = func.slotOffset(plainName(args.items[0]));
            const label = plainName(args.items[1]);
            const len = std.fmt.parseInt(i64, args.items[2], 10) catch 0;
            // Slice layout: pointer @0, length @8 (sa_std/core/slice.sal).
            try encoder.line(writer, "    movq {d}(%rbp), %r10", .{dest_off});
            try encoder.line(writer, "    leaq {s}(%rip), %rax", .{label});
            try writer.writeAll("    movq %rax, 0(%r10)\n");
            try encoder.line(writer, "    movq ${d}, 8(%r10)", .{len});
            continue;
        }
        if (std.mem.startsWith(u8, line, "EXPAND SLICE_GET_LEN ")) {
            const args = try splitOperandList(line["EXPAND SLICE_GET_LEN ".len..], func.var_offsets.allocator);
            if (args.items.len < 2) return error.BadOp;
            const dest_off = func.slotOffset(plainName(args.items[0]));
            const slice_off = func.slotOffset(plainName(args.items[1]));
            try encoder.line(writer, "    movq {d}(%rbp), %r10", .{slice_off});
            try writer.writeAll("    movq 8(%r10), %rax\n");
            try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{dest_off});
            continue;
        }
        // seg-63: builtin expansions for the sa_std/ptr.sa macros used by
        // SLA-emitted parsers. The asm backend does not resolve imported
        // .sa macros (same layering gap as the seg-62 thread macros), so
        // without these the EXPAND lines are silently skipped and the DOM
        // writes vanish. Keep the expansions byte-level and backend-local.
        if (std.mem.startsWith(u8, line, "EXPAND PTR_WRITE_U64 ")) {
            const args = try splitOperandList(line["EXPAND PTR_WRITE_U64 ".len..], func.var_offsets.allocator);
            if (args.items.len < 2) return error.BadOp;
            try evalOperand(writer, func, parseOperand(args.items[0]), "r10");
            try evalOperand(writer, func, parseOperand(args.items[1]), "rax");
            try writer.writeAll("    movq %rax, 0(%r10)\n");
            continue;
        }
        if (std.mem.startsWith(u8, line, "EXPAND PTR_READ_U64 ")) {
            const args = try splitOperandList(line["EXPAND PTR_READ_U64 ".len..], func.var_offsets.allocator);
            if (args.items.len < 2) return error.BadOp;
            try evalOperand(writer, func, parseOperand(args.items[1]), "r10");
            try writer.writeAll("    movq 0(%r10), %rax\n");
            try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(plainName(args.items[0]))});
            continue;
        }
        if (std.mem.startsWith(u8, line, "EXPAND PTR_BYTE_ADD ")) {
            const args = try splitOperandList(line["EXPAND PTR_BYTE_ADD ".len..], func.var_offsets.allocator);
            if (args.items.len < 3) return error.BadOp;
            try evalOperand(writer, func, parseOperand(args.items[1]), "r10");
            try evalOperand(writer, func, parseOperand(args.items[2]), "rax");
            try writer.writeAll("    addq %rax, %r10\n");
            try encoder.line(writer, "    movq %r10, {d}(%rbp)", .{func.slotOffset(plainName(args.items[0]))});
            continue;
        }
        if (std.mem.startsWith(u8, line, "EXPAND PTR_BYTE_AT ")) {
            const args = try splitOperandList(line["EXPAND PTR_BYTE_AT ".len..], func.var_offsets.allocator);
            if (args.items.len < 3) return error.BadOp;
            try evalOperand(writer, func, parseOperand(args.items[1]), "r10");
            try evalOperand(writer, func, parseOperand(args.items[2]), "rax");
            try writer.writeAll("    addq %rax, %r10\n    movzbl 0(%r10), %eax\n");
            try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(plainName(args.items[0]))});
            continue;
        }
        // SEG-78: `PTR_SCAN_U8 <out>, <ptr>, <byte>, <n>` is the asm fast
        // face of the closed pointer-builtin set. It returns the index of
        // the first <byte> in <ptr>[0..<n>], or <n> when absent, so it is a
        // drop-in memchr/scan_u8. The SLA SWAR scan loop costs a store and
        // a load for every one of its word temporaries on this unoptimising
        // emitter; this lowers one call to a register-only SSE2 loop.
        //
        // The fast path is pcmpeqb/pmovmskb, not `repne scasb`: a same-host
        // microbench (tmp_seg78/scan_micro.sa, 2M scans of 32 bytes) put
        // repne at 401 ms versus 80 ms for a plain scalar loop (5x slower
        // on this Skylake Xeon, where SCAS lacks the ERMSB fast path). The
        // vector loop does 16 bytes per iteration and a scalar tail for
        // the remainder, so it beats both without changing the contract.
        // Scratch: rdi=current ptr, r8=base, rcx=remaining, r10=n,
        // r9=needle byte, rax=mask/lane/result, xmm0/xmm1 compare.
        if (std.mem.startsWith(u8, line, "EXPAND PTR_SCAN_U8 ")) {
            const args = try splitOperandList(line["EXPAND PTR_SCAN_U8 ".len..], func.var_offsets.allocator);
            if (args.items.len < 4) return error.BadOp;
            const suffix = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_scan_{d}", .{ func.name, func.scan_seq });
            func.scan_seq += 1;
            const vec32_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_vec32", .{suffix});
            const vec_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_vec", .{suffix});
            const tail_hit_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_tail_hit", .{suffix});
            const tail_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_tail", .{suffix});
            const scalar_tail_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_scalar_tail", .{suffix});
            const hit_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_hit", .{suffix});
            const index_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_index", .{suffix});
            const miss_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_miss", .{suffix});
            const end_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_end", .{suffix});
            try evalOperand(writer, func, parseOperand(args.items[1]), "rdi");
            try evalOperand(writer, func, parseOperand(args.items[2]), "rax");
            try evalOperand(writer, func, parseOperand(args.items[3]), "r10");
            try writer.writeAll("    movq %r10, %rcx\n    movq %rdi, %r8\n    movq %rax, %r9\n");
            try encoder.line(writer, "    testq %rcx, %rcx\n    jz {s}", .{miss_label});
            // Broadcast the byte into all 32 lanes of ymm1. GPR->ymm
            // `vpbroadcastb` is EVEX-only (AVX-512BW); xmm->ymm is VEX and
            // runs on AVX2. `vmovd` leaves xmm1's low lane usable by the
            // SSE2 loop below, and dropping the punpck chain keeps byte
            // 0x62 (EVEX prefix / punpckldq opcode) out of the scan loop.
            try writer.writeAll("    vmovd %r9d, %xmm1\n    vpbroadcastb %xmm1, %ymm1\n");
            try encoder.label(writer, vec32_label);
            try writer.writeAll("    cmpq $32, %rcx\n");
            try encoder.line(writer, "    jb {s}", .{vec_label});
            try writer.writeAll("    vmovdqu (%rdi), %ymm0\n    vpcmpeqb %ymm1, %ymm0, %ymm0\n");
            try writer.writeAll("    vpmovmskb %ymm0, %eax\n    testl %eax, %eax\n");
            try encoder.line(writer, "    jnz {s}", .{hit_label});
            try writer.writeAll("    addq $32, %rdi\n    subq $32, %rcx\n");
            try encoder.line(writer, "    jmp {s}", .{vec32_label});
            try encoder.label(writer, vec_label);
            try writer.writeAll("    cmpq $16, %rcx\n");
            try encoder.line(writer, "    jb {s}", .{tail_label});
            try writer.writeAll("    movdqu (%rdi), %xmm0\n    pcmpeqb %xmm1, %xmm0\n");
            try writer.writeAll("    pmovmskb %xmm0, %eax\n    testl %eax, %eax\n");
            try encoder.line(writer, "    jnz {s}", .{hit_label});
            try writer.writeAll("    addq $16, %rdi\n    subq $16, %rcx\n");
            try encoder.line(writer, "    jmp {s}", .{vec_label});
            try encoder.label(writer, tail_label);
            // SEG-83: 8..15 bytes left are handled by one masked 16-byte
            // compare instead of up to 15 scalar iterations.
            try writer.writeAll("    testq %rcx, %rcx\n");
            try encoder.line(writer, "    jz {s}", .{miss_label});
            try writer.writeAll("    cmpq $8, %rcx\n");
            try encoder.line(writer, "    jb {s}", .{scalar_tail_label});
            try writer.writeAll("    movdqu (%rdi), %xmm0\n    pcmpeqb %xmm1, %xmm0\n    pmovmskb %xmm0, %eax\n");
            try writer.writeAll("    movl $1, %edx\n    shll %cl, %edx\n    decl %edx\n    andl %edx, %eax\n");
            try writer.writeAll("    testl %eax, %eax\n");
            try encoder.line(writer, "    jnz {s}", .{hit_label});
            try writer.writeAll("    addq %rcx, %rdi\n    xorl %ecx, %ecx\n");
            try encoder.line(writer, "    jmp {s}", .{miss_label});
            try encoder.label(writer, scalar_tail_label);
            try writer.writeAll("    cmpb %r9b, (%rdi)\n");
            try encoder.line(writer, "    je {s}", .{tail_hit_label});
            try writer.writeAll("    incq %rdi\n    decq %rcx\n");
            try encoder.line(writer, "    jmp {s}", .{scalar_tail_label});
            try encoder.label(writer, tail_hit_label);
            try writer.writeAll("    xorl %eax, %eax\n");
            try encoder.line(writer, "    jmp {s}", .{index_label});
            try encoder.label(writer, hit_label);
            try writer.writeAll("    bsfl %eax, %eax\n");
            try encoder.label(writer, index_label);
            // SEG-83: fold the hit-index into two instructions instead of
            // four. %rdi is the vector-block start and %r8 the base; the
            // caller reloads all live values from slots after this intrinsic.
            try writer.writeAll("    subq %r8, %rdi\n    addq %rdi, %rax\n");
            try encoder.line(writer, "    jmp {s}", .{end_label});
            try encoder.label(writer, miss_label);
            // Miss (including n == 0): return n, unchanged.
            try writer.writeAll("    movq %r10, %rax\n");
            try writer.writeAll("    vzeroupper\n");
            try encoder.label(writer, end_label);
            try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(plainName(args.items[0]))});
            continue;
        }
        // SEG-78: two-byte sibling of PTR_SCAN_U8. The JSON string scan
        // needs the first quote OR backslash; doing it in one vector pass
        // halves the scan work versus two single-byte calls. Scratch adds
        // r10=second byte, r11=n, xmm2/xmm3 for the second compare.
        if (std.mem.startsWith(u8, line, "EXPAND PTR_SCAN_U8_PAIR ")) {
            const args = try splitOperandList(line["EXPAND PTR_SCAN_U8_PAIR ".len..], func.var_offsets.allocator);
            if (args.items.len < 5) return error.BadOp;
            const suffix = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_scanpair_{d}", .{ func.name, func.scan_seq });
            func.scan_seq += 1;
            const vec32_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_vec32", .{suffix});
            const vec_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_vec", .{suffix});
            const tail_hit_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_tail_hit", .{suffix});
            const tail_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_tail", .{suffix});
            const scalar_tail_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_scalar_tail", .{suffix});
            const hit_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_hit", .{suffix});
            const index_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_index", .{suffix});
            const miss_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_miss", .{suffix});
            const end_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_end", .{suffix});
            try evalOperand(writer, func, parseOperand(args.items[1]), "rdi");
            try evalOperand(writer, func, parseOperand(args.items[2]), "rax");
            try writer.writeAll("    movq %rax, %r9\n");
            try evalOperand(writer, func, parseOperand(args.items[3]), "rax");
            try writer.writeAll("    movq %rax, %r10\n");
            try evalOperand(writer, func, parseOperand(args.items[4]), "r11");
            try writer.writeAll("    movq %rdi, %r8\n    movq %r11, %rcx\n");
            try encoder.line(writer, "    testq %rcx, %rcx\n    jz {s}", .{miss_label});
            // Broadcast both needle bytes into ymm1/ymm2. GPR->ymm
            // `vpbroadcastb` is EVEX-only (AVX-512BW); xmm->ymm is VEX and
            // runs on AVX2. The xmm low lanes stay valid for the SSE2 loop,
            // and removing the punpck chain keeps byte 0x62 out of the loop.
            try writer.writeAll("    vmovd %r9d, %xmm1\n    vpbroadcastb %xmm1, %ymm1\n");
            try writer.writeAll("    vmovd %r10d, %xmm2\n    vpbroadcastb %xmm2, %ymm2\n");
            try encoder.label(writer, vec32_label);
            try writer.writeAll("    cmpq $32, %rcx\n");
            try encoder.line(writer, "    jb {s}", .{vec_label});
            try writer.writeAll("    vmovdqu (%rdi), %ymm0\n    vmovdqa %ymm0, %ymm3\n");
            try writer.writeAll("    vpcmpeqb %ymm1, %ymm0, %ymm0\n    vpcmpeqb %ymm2, %ymm3, %ymm3\n");
            try writer.writeAll("    vpor %ymm3, %ymm0, %ymm0\n    vpmovmskb %ymm0, %eax\n    testl %eax, %eax\n");
            try encoder.line(writer, "    jnz {s}", .{hit_label});
            try writer.writeAll("    addq $32, %rdi\n    subq $32, %rcx\n");
            try encoder.line(writer, "    jmp {s}", .{vec32_label});
            try encoder.label(writer, vec_label);
            try writer.writeAll("    cmpq $16, %rcx\n");
            try encoder.line(writer, "    jb {s}", .{tail_label});
            try writer.writeAll("    movdqu (%rdi), %xmm0\n    movdqa %xmm0, %xmm3\n");
            try writer.writeAll("    pcmpeqb %xmm1, %xmm0\n    pcmpeqb %xmm2, %xmm3\n");
            try writer.writeAll("    por %xmm3, %xmm0\n    pmovmskb %xmm0, %eax\n    testl %eax, %eax\n");
            try encoder.line(writer, "    jnz {s}", .{hit_label});
            try writer.writeAll("    addq $16, %rdi\n    subq $16, %rcx\n");
            try encoder.line(writer, "    jmp {s}", .{vec_label});
            try encoder.label(writer, tail_label);
            // SEG-83: 8..15 bytes left are handled by one masked 16-byte
            // compare instead of up to 15 scalar iterations.
            try writer.writeAll("    testq %rcx, %rcx\n");
            try encoder.line(writer, "    jz {s}", .{miss_label});
            try writer.writeAll("    cmpq $8, %rcx\n");
            try encoder.line(writer, "    jb {s}", .{scalar_tail_label});
            try writer.writeAll("    movdqu (%rdi), %xmm0\n    movdqa %xmm0, %xmm3\n");
            try writer.writeAll("    pcmpeqb %xmm1, %xmm0\n    pcmpeqb %xmm2, %xmm3\n");
            try writer.writeAll("    por %xmm3, %xmm0\n    pmovmskb %xmm0, %eax\n");
            try writer.writeAll("    movl $1, %edx\n    shll %cl, %edx\n    decl %edx\n    andl %edx, %eax\n");
            try writer.writeAll("    testl %eax, %eax\n");
            try encoder.line(writer, "    jnz {s}", .{hit_label});
            try writer.writeAll("    addq %rcx, %rdi\n    xorl %ecx, %ecx\n");
            try encoder.line(writer, "    jmp {s}", .{miss_label});
            try encoder.label(writer, scalar_tail_label);
            try writer.writeAll("    cmpb %r9b, (%rdi)\n");
            try encoder.line(writer, "    je {s}", .{tail_hit_label});
            try writer.writeAll("    cmpb %r10b, (%rdi)\n");
            try encoder.line(writer, "    je {s}", .{tail_hit_label});
            try writer.writeAll("    incq %rdi\n    decq %rcx\n");
            try encoder.line(writer, "    jmp {s}", .{scalar_tail_label});
            try encoder.label(writer, tail_hit_label);
            try writer.writeAll("    xorl %eax, %eax\n");
            try encoder.line(writer, "    jmp {s}", .{index_label});
            try encoder.label(writer, hit_label);
            try writer.writeAll("    bsfl %eax, %eax\n");
            try encoder.label(writer, index_label);
            // SEG-83: fold the hit-index into two instructions instead of
            // four. %rdi is the vector-block start and %r8 the base; the
            // caller reloads all live values from slots after this intrinsic.
            try writer.writeAll("    subq %r8, %rdi\n    addq %rdi, %rax\n");
            try encoder.line(writer, "    jmp {s}", .{end_label});
            try encoder.label(writer, miss_label);
            try writer.writeAll("    movq %r11, %rax\n");
            try writer.writeAll("    vzeroupper\n");
            try encoder.label(writer, end_label);
            try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(plainName(args.items[0]))});
            continue;
        }
        // SEG-79: `PTR_SKIP_WS <out>, <ptr>, <n>, <start>` is the asm fast
        // face of the whitespace skip used on every JSON value boundary.
        // The SLA body spends ~100 emitted instructions (mostly
        // `movq -N(%rbp), %rax` / `movq %rax, -M(%rbp)` pairs for its
        // temporaries) plus a call on what is one byte load and four
        // compares on the corpora. Lower it to a register-only byte loop:
        // rdi=base, rax=index, r10=n, rcx=byte. Per-site labels keep every
        // call site independent; whitespace-free input executes only the
        // head test and the four compares, with no frame traffic at all.
        if (std.mem.startsWith(u8, line, "EXPAND PTR_SKIP_WS ")) {
            const args = try splitOperandList(line["EXPAND PTR_SKIP_WS ".len..], func.var_offsets.allocator);
            if (args.items.len < 4) return error.BadOp;
            const suffix = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_skipws_{d}", .{ func.name, func.skip_seq });
            func.skip_seq += 1;
            const head_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_head", .{suffix});
            const next_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_next", .{suffix});
            const done_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_done", .{suffix});
            try evalOperand(writer, func, parseOperand(args.items[1]), "rdi");
            try evalOperand(writer, func, parseOperand(args.items[2]), "r10");
            try evalOperand(writer, func, parseOperand(args.items[3]), "rax");
            try encoder.label(writer, head_label);
            try writer.writeAll("    cmpq %r10, %rax\n");
            try encoder.line(writer, "    jae {s}", .{done_label});
            try writer.writeAll("    movzbl (%rdi,%rax), %ecx\n");
            // Four whitespace bytes are ORed: any match advances the index,
            // only a byte that matches none of them ends the scan. Using
            // `jne done` on each compare would stop on the first byte that
            // is not *that* whitespace byte, which rejects every whitespace
            // run. Keep the `je next` chain explicit so the emitted control
            // flow matches the portable macro and the SLA source exactly.
            try writer.writeAll("    cmpq $32, %rcx\n");
            try encoder.line(writer, "    je {s}", .{next_label});
            try writer.writeAll("    cmpq $9, %rcx\n");
            try encoder.line(writer, "    je {s}", .{next_label});
            try writer.writeAll("    cmpq $10, %rcx\n");
            try encoder.line(writer, "    je {s}", .{next_label});
            try writer.writeAll("    cmpq $13, %rcx\n");
            try encoder.line(writer, "    je {s}", .{next_label});
            try encoder.line(writer, "    jmp {s}", .{done_label});
            try encoder.label(writer, next_label);
            try writer.writeAll("    incq %rax\n");
            try encoder.line(writer, "    jmp {s}", .{head_label});
            try encoder.label(writer, done_label);
            try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(plainName(args.items[0]))});
            continue;
        }
        // SEG-79: `PTR_WRITE_NODE <out>, <arena>, <idx>, <kind>, <payload>,
        // <link>, <key_len>, <parent>` writes the five words of one 40-byte
        // DOM node with a single base computation. The generic SLA body
        // lowers each of its five writes through a pointer temporary and a
        // materialised offset (about 80 instructions per node); this is
        // ~15 instructions and no frame traffic on the asm route.
        if (std.mem.startsWith(u8, line, "EXPAND PTR_WRITE_NODE ")) {
            const args = try splitOperandList(line["EXPAND PTR_WRITE_NODE ".len..], func.var_offsets.allocator);
            if (args.items.len < 8) return error.BadOp;
            try evalOperand(writer, func, parseOperand(args.items[1]), "r10");
            try evalOperand(writer, func, parseOperand(args.items[2]), "rax");
            try writer.writeAll("    leaq (%rax,%rax,4), %rax\n    shlq $3, %rax\n");
            try writer.writeAll("    addq %rax, %r10\n");
            const fields = [_][]const u8{ args.items[3], args.items[4], args.items[5], args.items[6], args.items[7] };
            for (fields, 0..) |field, i| {
                try evalOperand(writer, func, parseOperand(field), "rax");
                try encoder.line(writer, "    movq %rax, {d}(%r10)", .{i * 8});
            }
            try evalOperand(writer, func, parseOperand(args.items[2]), "rax");
            try writer.writeAll("    addq $1, %rax\n");
            try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(plainName(args.items[0]))});
            continue;
        }
        if (expandDest(line) != null) continue;
        if (std.mem.endsWith(u8, line, ":")) {
            try encoder.label(writer, try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_{s}", .{ func.name, std.mem.trimEnd(u8, line, ":") }));
            continue;
        }
        // E3: allocate a runtime-sized stack region at the point the SA
        // statement executes. `leave` restores %rsp from %rbp on return, so
        // no explicit unwind is required. The value expression is evaluated
        // here (not in the prologue) because it may be a local assigned above.
        if (std.mem.indexOf(u8, line, "= stack_alloc")) |eq| {
            const dest = std.mem.trim(u8, line[0..eq], " \t");
            const expr = std.mem.trim(u8, line[eq + "= stack_alloc".len ..], " \t");
            if (func.dyn_stack.contains(dest)) {
                try evalOperand(writer, func, parseOperand(expr), "rax");
                try writer.writeAll("    subq %rax, %rsp\n");
                try encoder.line(writer, "    movq %rsp, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
        }
        if (std.mem.startsWith(u8, line, "stack_alloc") or std.mem.startsWith(u8, line, "@")) continue;
        if (line.len >= 2 and line[0] == '$' and line[line.len - 1] == '$') {
            // InstKind.native: `$...$` inline asm (flattener/line_classifier.zig:439).
            // An empty `asm sideeffect ""` is a no-op (emit_c/linear.zig:464);
            // otherwise splice the quoted asm text straight into GNU as output.
            const body = line[1 .. line.len - 1];
            if (std.mem.indexOf(u8, body, "asm sideeffect \"")) |q| {
                const start = q + "asm sideeffect \"".len;
                const rel = std.mem.indexOfScalar(u8, body[start..], '"') orelse return error.BadNative;
                var it = std.mem.splitSequence(u8, body[start .. start + rel], "\\0A");
                while (it.next()) |ins| {
                    const t = std.mem.trim(u8, ins, " \t");
                    if (t.len != 0) try encoder.line(writer, "    {s}", .{t});
                }
            }
            continue;
        }
        try recordWidth(func, line);
        // `ret` is the flattened spelling of `return` (flattener/
        // line_classifier_direct.zig:184), e.g. sa_std/tree_sitter/ts_array.sa.
        if (std.mem.eql(u8, line, "ret")) {
            try writer.writeAll("    leave\n    ret\n");
            continue;
        }
        if (std.mem.startsWith(u8, line, "return")) {
            const rest = std.mem.trim(u8, line[6..], " \t");
            if (rest.len != 0) try evalOperand(writer, func, parseOperand(rest), "rax");
            if (func.fallible) {
                // Wire layout: {u32 status @0, T payload @8}; return its address.
                try writer.writeAll("    leaq __sa_fallible_buf(%rip), %r10\n");
                try writer.writeAll("    movq %rax, 8(%r10)\n");
                try writer.writeAll("    testq %rax, %rax\n    setne %dl\n    movzbq %dl, %rax\n    movl %eax, 0(%r10)\n");
                try writer.writeAll("    movq %r10, %rax\n");
            }
            try writer.writeAll("    leave\n    ret\n");
            continue;
        }
        if (std.mem.startsWith(u8, line, "jmp")) {
            const target = std.mem.trim(u8, line[3..], " \t");
            try encoder.line(writer, "    jmp {s}_{s}", .{ func.name, target });
            continue;
        }
        if (std.mem.startsWith(u8, line, "br_null")) {
            const arrow = std.mem.indexOf(u8, line, "->") orelse return error.BadBranch;
            const cond = std.mem.trim(u8, line[7..arrow], " \t");
            const targets = try splitOperandList(line[arrow + 2 ..], func.var_offsets.allocator);
            if (targets.items.len < 2) return error.BadBranch;
            try evalOperand(writer, func, parseOperand(cond), "rax");
            try writer.writeAll("    cmpq $0, %rax\n");
            try encoder.line(writer, "    je {s}_{s}", .{ func.name, std.mem.trim(u8, targets.items[0], " \t") });
            try encoder.line(writer, "    jmp {s}_{s}", .{ func.name, std.mem.trim(u8, targets.items[1], " \t") });
            continue;
        }
        if (isBranch(line)) {
            const arrow = std.mem.indexOf(u8, line, "->") orelse return error.BadBranch;
            const cond = std.mem.trim(u8, line[2..arrow], " \t");
            const targets = try splitOperandList(line[arrow + 2 ..], func.var_offsets.allocator);
            if (targets.items.len < 2) return error.BadBranch;
            try evalOperand(writer, func, parseOperand(cond), "rax");
            try writer.writeAll("    cmpq $0, %rax\n");
            try encoder.line(writer, "    jne {s}_{s}", .{ func.name, std.mem.trim(u8, targets.items[0], " \t") });
            try encoder.line(writer, "    jmp {s}_{s}", .{ func.name, std.mem.trim(u8, targets.items[1], " \t") });
            continue;
        }
        if (std.mem.startsWith(u8, line, "atomic_store ")) {
            const rest = line[13..];
            const comma = std.mem.indexOfScalar(u8, rest, ',') orelse return error.BadStore;
            const target = parseOperand(std.mem.trim(u8, rest[0..comma], " \t"));
            var value_text = std.mem.trim(u8, rest[comma + 1 ..], " \t");
            var size: []const u8 = "i64";
            if (std.mem.indexOf(u8, value_text, " as ")) |as_idx| {
                size = firstWord(std.mem.trim(u8, value_text[as_idx + 4 ..], " \t"));
                value_text = std.mem.trim(u8, value_text[0..as_idx], " \t");
            }
            const mem = try targetMem(writer, func, target);
            try evalOperand(writer, func, parseOperand(value_text), "rax");
            try storeReg(writer, mem, size);
            continue;
        }
        if (std.mem.indexOf(u8, line, " = cmpxchg ")) |eq| {
            const dests = std.mem.trim(u8, line[0..eq], " \t");
            const text = std.mem.trim(u8, line[eq + 11 ..], " \t");
            const args = try splitOperandList(text, func.var_offsets.allocator);
            if (args.items.len < 3) return error.BadOp;
            const target = parseOperand(std.mem.trim(u8, args.items[0], " \t"));
            const mem = try targetMem(writer, func, target);
            var desired = std.mem.trim(u8, args.items[2], " \t");
            if (std.mem.indexOf(u8, desired, " as ")) |as_idx| desired = std.mem.trim(u8, desired[0..as_idx], " \t");
            try evalOperand(writer, func, parseOperand(std.mem.trim(u8, args.items[1], " \t")), "rax");
            try evalOperand(writer, func, parseOperand(desired), "rcx");
            try encoder.line(writer, "    lock cmpxchgq %rcx, {s}", .{mem});
            try writer.writeAll("    sete %dl\n    movzbq %dl, %rdx\n");
            var dit = std.mem.splitScalar(u8, dests, ',');
            const old_dest = std.mem.trim(u8, dit.next() orelse return error.BadOp, " \t");
            const ok_dest = std.mem.trim(u8, dit.next() orelse return error.BadOp, " \t");
            try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(old_dest)});
            try encoder.line(writer, "    movq %rdx, {d}(%rbp)", .{func.slotOffset(ok_dest)});
            continue;
        }
        // Bulk byte-copy primitive: emit one inline rep movsb block instead
        // of a per-byte store loop. dst->rdi, src->rsi, count->rcx are all
        // scratch registers in the frame layout used by this backend.
        if (std.mem.startsWith(u8, line, "memcpy ")) {
            const args = try splitOperandList(line[7..], func.var_offsets.allocator);
            if (args.items.len < 3) return error.BadOp;
            try evalOperand(writer, func, parseOperand(std.mem.trim(u8, args.items[0], " \t")), "rdi");
            try evalOperand(writer, func, parseOperand(std.mem.trim(u8, args.items[1], " \t")), "rsi");
            try evalOperand(writer, func, parseOperand(std.mem.trim(u8, args.items[2], " \t")), "rcx");
            try writer.writeAll("    cld\n    rep movsb\n");
            continue;
        }
        // Bulk byte-fill primitive: emit one inline rep stosb block instead
        // of a per-byte store loop. al = val, rdi = dst, rcx = count are all
        // scratch registers in the frame layout used by this backend.
        if (std.mem.startsWith(u8, line, "memset ")) {
            const args = try splitOperandList(line[7..], func.var_offsets.allocator);
            if (args.items.len < 3) return error.BadOp;
            try evalOperand(writer, func, parseOperand(std.mem.trim(u8, args.items[0], " \t")), "rdi");
            try evalOperand(writer, func, parseOperand(std.mem.trim(u8, args.items[1], " \t")), "rax");
            try evalOperand(writer, func, parseOperand(std.mem.trim(u8, args.items[2], " \t")), "rcx");
            try writer.writeAll("    cld\n    rep stosb\n");
            continue;
        }
        // Overlap-safe bulk byte-copy: unlike memcpy the two regions may
        // overlap, so the copy direction is chosen at run time. dst<=src
        // (including the identical case) or no overlap -> forward rep
        // movsb; dst>src AND overlapping (dst < src+n) -> std + rep movsb
        // (backward) then cld. A leading cld guarantees DF=0 on every exit
        // path, including n==0 (DF discipline matches seg-50 memcpy).
        if (std.mem.startsWith(u8, line, "memmove ")) {
            const args = try splitOperandList(line[8..], func.var_offsets.allocator);
            if (args.items.len < 3) return error.BadOp;
            try evalOperand(writer, func, parseOperand(std.mem.trim(u8, args.items[0], " \t")), "rdi");
            try evalOperand(writer, func, parseOperand(std.mem.trim(u8, args.items[1], " \t")), "rsi");
            try evalOperand(writer, func, parseOperand(std.mem.trim(u8, args.items[2], " \t")), "rcx");
            const suffix = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_mmv_{d}", .{ func.name, func.mmv_seq });
            func.mmv_seq += 1;
            const fwd_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_fwd", .{suffix});
            const end_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_end", .{suffix});
            try writer.writeAll("    cld\n    testq %rcx, %rcx\n");
            try encoder.line(writer, "    jz {s}", .{end_label});
            // rax = dst - src (unsigned). jbe covers dst<=src and the
            // underflow case dst<src, both of which want a forward copy.
            try writer.writeAll("    movq %rdi, %rax\n    subq %rsi, %rax\n");
            try encoder.line(writer, "    jbe {s}", .{fwd_label});
            // dst>src: forward is still safe when n <= dst-src (no overlap).
            try writer.writeAll("    cmpq %rax, %rcx\n");
            try encoder.line(writer, "    jbe {s}", .{fwd_label});
            // dst>src and dst<src+n: overlapping upward move, copy high->low.
            // With DF=1 rep movsb decrements the pointers AFTER each byte, so
            // it still starts at the low end; aim rdi/rsi at the last byte
            // (dst+n-1 / src+n-1) to get a true high-to-low copy.
            try writer.writeAll("    addq %rcx, %rdi\n    addq %rcx, %rsi\n    decq %rdi\n    decq %rsi\n");
            try writer.writeAll("    std\n    rep movsb\n    cld\n");
            try encoder.line(writer, "    jmp {s}", .{end_label});
            try encoder.label(writer, fwd_label);
            try writer.writeAll("    rep movsb\n");
            try encoder.label(writer, end_label);
            continue;
        }
        if (std.mem.startsWith(u8, line, "store ")) {
            const rest = line[6..];
            const comma = std.mem.indexOfScalar(u8, rest, ',') orelse return error.BadStore;
            const target = parseOperand(std.mem.trim(u8, rest[0..comma], " \t"));
            var value_text = std.mem.trim(u8, rest[comma + 1 ..], " \t");
            var size: []const u8 = "i64";
            if (std.mem.indexOf(u8, value_text, " as ")) |as_idx| {
                size = firstWord(std.mem.trim(u8, value_text[as_idx + 4 ..], " \t"));
                value_text = std.mem.trim(u8, value_text[0..as_idx], " \t");
            }
            const mem = try targetMem(writer, func, target);
            try evalOperand(writer, func, parseOperand(value_text), "rax");
            try storeReg(writer, mem, size);
            continue;
        }
        if (std.mem.indexOfScalar(u8, line, '=')) |eq| {
            const dest = firstWord(std.mem.trim(u8, line[0..eq], " \t"));
            var rhs = std.mem.trim(u8, line[eq + 1 ..], " \t");
            if (std.mem.startsWith(u8, rhs, "atomic_load ")) rhs = rhs["atomic_".len..];
            // InstKind.try_ is rendered as `early_return` in SAB
            // (flattener/renderwithtokenreplacements.zig:541). Accept both the
            // `? r` source form and its flattened `early_return r` spelling;
            // both unwrap the fallible wire payload (status@0, payload@8).
            var try_src: ?[]const u8 = null;
            if (rhs.len > 0 and rhs[0] == '?')
                try_src = std.mem.trim(u8, rhs[1..], " \t")
            else if (std.mem.startsWith(u8, rhs, "early_return "))
                try_src = std.mem.trim(u8, rhs[13..], " \t");
            if (try_src) |src| {
                try evalOperand(writer, func, parseOperand(src), "rax");
                try writer.writeAll("    movq 8(%rax), %rax\n");
                try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            // Variadic batch: a real SysV register-save ABI needs a host/libc
            // runtime (interp/interpreter_execfunction.zig returns
            // UnsupportedVariadic; no sa_std/rosetta instance exists). Accept
            // the assignment forms as an explicit zero stub — see GAPS_T4.md E.
            if (std.mem.startsWith(u8, rhs, "va_start") or std.mem.startsWith(u8, rhs, "va_arg")) {
                try encoder.line(writer, "    movq $0, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "stack_alloc")) continue;
            if (std.mem.startsWith(u8, rhs, "call ")) {
                try emitCall(writer, func, dest, rhs[5..]);
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "call_indirect ")) {
                try emitIndirectCall(writer, func, dest, rhs[14..]);
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "atomic_rmw_")) {
                const rest = rhs["atomic_rmw_".len..];
                const space = std.mem.indexOfScalar(u8, rest, ' ') orelse return error.BadOp;
                const op = rest[0..space];
                const args = try splitOperandList(rest[space + 1 ..], func.var_offsets.allocator);
                if (args.items.len < 2) return error.BadOp;
                const target = parseOperand(std.mem.trim(u8, args.items[0], " \t"));
                const mem = try targetMem(writer, func, target);
                var value_text = std.mem.trim(u8, args.items[1], " \t");
                if (std.mem.indexOf(u8, value_text, " as ")) |as_idx| value_text = std.mem.trim(u8, value_text[0..as_idx], " \t");
                try loadReg(writer, mem, "i64");
                try evalOperand(writer, func, parseOperand(value_text), "rcx");
                const minmax = std.mem.eql(u8, op, "min") or std.mem.eql(u8, op, "max") or
                    std.mem.eql(u8, op, "umin") or std.mem.eql(u8, op, "umax");
                if (minmax) {
                    const keep = if (std.mem.eql(u8, op, "min")) "jle" else if (std.mem.eql(u8, op, "max")) "jge" else if (std.mem.eql(u8, op, "umin")) "jbe" else "jae";
                    const suffix = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_rmw_{d}", .{ func.name, func.rmw_seq });
                    func.rmw_seq += 1;
                    const loop_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_loop", .{suffix});
                    const done_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_done", .{suffix});
                    const retry_label = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_retry", .{suffix});
                    // r8 holds the value observed at entry (the returned old value).
                    try writer.writeAll("    movq %rax, %r8\n");
                    try encoder.label(writer, loop_label);
                    try writer.writeAll("    movq %r8, %rax\n");
                    try writer.writeAll("    cmpq %rcx, %rax\n");
                    try encoder.line(writer, "    {s} {s}", .{ keep, done_label });
                    try encoder.line(writer, "    lock cmpxchgq %rcx, {s}", .{mem});
                    try encoder.line(writer, "    jne {s}", .{retry_label});
                    try encoder.line(writer, "    jmp {s}", .{done_label});
                    try encoder.label(writer, retry_label);
                    try writer.writeAll("    movq %rax, %r8\n");
                    try encoder.line(writer, "    jmp {s}", .{loop_label});
                    try encoder.label(writer, done_label);
                    try writer.writeAll("    movq %r8, %rax\n");
                } else {
                    try encoder.line(writer, "    lock {s}q %rcx, {s}", .{ op, mem });
                }
                try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "load ")) {
                const load_text = rhs[5..];
                var size: []const u8 = "i64";
                var addr_text = load_text;
                if (std.mem.indexOf(u8, load_text, " as ")) |as_idx| {
                    size = firstWord(std.mem.trim(u8, load_text[as_idx + 4 ..], " \t"));
                    addr_text = std.mem.trim(u8, load_text[0..as_idx], " \t");
                }
                const target = parseOperand(addr_text);
                const mem = try targetMem(writer, func, target);
                try loadReg(writer, mem, size);
                try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
                // A `load ... as ptr` yields a pointer: later `dest+off`
                // accesses must dereference it (heap), not index the frame
                // slot holding it. Two recorded shapes: (t100k) rec_0_1 stored
                // the field sum into r's slot instead of the heap record, then
                // freed the integer -> SIGSEGV; (SLA pointer slots) `r =
                // stack_alloc 8; store r+0, p as ptr; q = load r+0 as ptr`
                // hands the loaded pointer to later `store q+off` / `load q+off`.
                if (std.mem.eql(u8, size, "ptr")) try func.heap_vars.put(dest, {});
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "alloc ")) {
                const amount = std.mem.trim(u8, rhs[6..], " \t");
                const n = stackAllocSize(amount);
                try writer.writeAll("    movq __sa_heap_off(%rip), %rax\n    leaq __sa_heap(%rip), %r10\n    addq %r10, %rax\n");
                try encoder.line(writer, "    addq ${d}, __sa_heap_off(%rip)", .{n});
                try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "ptr_add ")) {
                const args = try splitOperandList(rhs[8..], func.var_offsets.allocator);
                if (args.items.len < 2) return error.BadOp;
                try evalOperand(writer, func, parseOperand(args.items[0]), "rax");
                try evalOperand(writer, func, parseOperand(args.items[1]), "rcx");
                try writer.writeAll("    addq %rcx, %rax\n");
                try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
                try func.heap_vars.put(dest, {});
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "take ")) {
                var take_text = std.mem.trim(u8, rhs[5..], " \t");
                if (std.mem.indexOf(u8, take_text, " as ")) |as_idx| take_text = std.mem.trim(u8, take_text[0..as_idx], " \t");
                const target = parseOperand(take_text);
                const mem = try targetMem(writer, func, target);
                try loadReg(writer, mem, "i64");
                try encoder.line(writer, "    movq $0, {s}", .{mem});
                try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "sext ")) {
                var operand = std.mem.trim(u8, rhs[5..], " \t");
                if (std.mem.indexOf(u8, operand, " as ")) |as_idx| operand = std.mem.trim(u8, operand[0..as_idx], " \t");
                try emitExtend(writer, func, dest, operand, true);
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "zext ")) {
                var operand = std.mem.trim(u8, rhs[5..], " \t");
                if (std.mem.indexOf(u8, operand, " as ")) |as_idx| operand = std.mem.trim(u8, operand[0..as_idx], " \t");
                try emitExtend(writer, func, dest, operand, false);
                continue;
            }
            const unary_kinds = [_][]const u8{ "bitcast", "assume_borrow", "assume_safe", "inext", "trunc" };
            var handled_unary = false;
            for (unary_kinds) |kind| {
                if (!std.mem.startsWith(u8, rhs, kind) or rhs.len <= kind.len or rhs[kind.len] != ' ') continue;
                var operand = std.mem.trim(u8, rhs[kind.len..], " \t");
                var target: []const u8 = "";
                if (std.mem.indexOf(u8, operand, " as ")) |as_idx| {
                    target = firstWord(std.mem.trim(u8, operand[as_idx + 4 ..], " \t"));
                    operand = std.mem.trim(u8, operand[0..as_idx], " \t");
                }
                try emitUnaryKind(writer, func, dest, kind, operand, target);
                handled_unary = true;
                break;
            }
            if (handled_unary) continue;
            const float_bins = [_][]const u8{ "fadd ", "fsub ", "fmul ", "fdiv ", "fcmp_" };
            var handled_float = false;
            for (float_bins) |kind| {
                if (!std.mem.startsWith(u8, rhs, kind)) continue;
                const space = std.mem.indexOfScalar(u8, rhs, ' ') orelse return error.BadOp;
                const op_name = rhs[0..space];
                const args = try splitOperandList(rhs[space + 1 ..], func.var_offsets.allocator);
                if (args.items.len < 2) return error.BadOp;
                try emitFloatBinary(writer, func, dest, op_name, args.items);
                handled_float = true;
                break;
            }
            if (handled_float) continue;
            if (std.mem.startsWith(u8, rhs, "uitofp ")) {
                var operand = std.mem.trim(u8, rhs[7..], " \t");
                if (std.mem.indexOf(u8, operand, " as ")) |as_idx| operand = std.mem.trim(u8, operand[0..as_idx], " \t");
                try evalOperand(writer, func, parseOperand(operand), "rax");
                const suffix = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_uitofp_{d}", .{ func.name, func.ui_seq });
                func.ui_seq += 1;
                const pos = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_pos", .{suffix});
                const done = try std.fmt.allocPrint(func.var_offsets.allocator, "{s}_done", .{suffix});
                try writer.writeAll("    testq %rax, %rax\n");
                try encoder.line(writer, "    jns {s}", .{pos});
                try writer.writeAll("    movq %rax, %rcx\n    shrq $1, %rcx\n    andq $1, %rax\n");
                try writer.writeAll("    cvtsi2sdq %rcx, %xmm0\n    addsd %xmm0, %xmm0\n");
                try writer.writeAll("    cvtsi2sdq %rax, %xmm1\n    addsd %xmm1, %xmm0\n");
                try encoder.line(writer, "    jmp {s}", .{done});
                try encoder.label(writer, pos);
                try writer.writeAll("    cvtsi2sdq %rax, %xmm0\n");
                try encoder.label(writer, done);
                try encoder.line(writer, "    movq %xmm0, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "sitofp ")) {
                var operand = std.mem.trim(u8, rhs[7..], " \t");
                var target: []const u8 = "";
                if (std.mem.indexOf(u8, operand, " as ")) |as_idx| {
                    target = firstWord(std.mem.trim(u8, operand[as_idx + 4 ..], " \t"));
                    operand = std.mem.trim(u8, operand[0..as_idx], " \t");
                }
                try evalOperand(writer, func, parseOperand(operand), "rax");
                try writer.writeAll("    cvtsi2sdq %rax, %xmm0\n");
                if (std.mem.eql(u8, target, "f32"))
                    try writer.writeAll("    cvtsd2ss %xmm0, %xmm0\n    cvtss2sd %xmm0, %xmm0\n");
                try encoder.line(writer, "    movq %xmm0, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "fptosi ")) {
                var operand = std.mem.trim(u8, rhs[7..], " \t");
                if (std.mem.indexOf(u8, operand, " as ")) |as_idx| operand = std.mem.trim(u8, operand[0..as_idx], " \t");
                try evalFloatOperand(writer, func, parseOperand(operand), "xmm0");
                try writer.writeAll("    cvttsd2si %xmm0, %rax\n");
                try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "fpext ")) {
                var operand = std.mem.trim(u8, rhs[6..], " \t");
                if (std.mem.indexOf(u8, operand, " as ")) |as_idx| operand = std.mem.trim(u8, operand[0..as_idx], " \t");
                try evalFloatOperand(writer, func, parseOperand(operand), "xmm0");
                try encoder.line(writer, "    movq %xmm0, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "fptrunc ")) {
                var operand = std.mem.trim(u8, rhs[8..], " \t");
                if (std.mem.indexOf(u8, operand, " as ")) |as_idx| operand = std.mem.trim(u8, operand[0..as_idx], " \t");
                try evalFloatOperand(writer, func, parseOperand(operand), "xmm0");
                try writer.writeAll("    cvtsd2ss %xmm0, %xmm0\n    cvtss2sd %xmm0, %xmm0\n");
                try encoder.line(writer, "    movq %xmm0, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            if (std.mem.startsWith(u8, rhs, "fneg ")) {
                try evalFloatOperand(writer, func, parseOperand(std.mem.trim(u8, rhs[5..], " \t")), "xmm0");
                try writer.writeAll("    movabsq $-9223372036854775808, %rax\n    movq %rax, %xmm1\n    xorps %xmm1, %xmm0\n");
                try encoder.line(writer, "    movq %xmm0, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            if (std.mem.indexOf(u8, rhs, " as ")) |as_idx| {
                const value_text = std.mem.trim(u8, rhs[0..as_idx], " \t");
                const size = std.mem.trim(u8, rhs[as_idx + 4 ..], " \t");
                try emitCast(writer, func, value_text, size);
                try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
                continue;
            }
            // InstKind.borrow: `dest = &name` / `&mut name`. A local slot
            // resolves to its frame address; an unknown name is a top-level
            // @const / vtable symbol (RIP-relative). The result is a pointer,
            // so later `name+off` accesses dereference it.
            if (rhs.len > 0 and rhs[0] == '&') {
                var name = std.mem.trim(u8, rhs[1..], " \t");
                if (std.mem.startsWith(u8, name, "mut ")) name = std.mem.trim(u8, name[4..], " \t");
                name = plainName(name);
                if (func.heap_vars.contains(name) or func.dyn_stack.contains(name)) {
                    // Pointer-valued slot: borrow = value copy (the slot already
                    // holds the address); matches interpreter/emit_c/emit_js.
                    try encoder.line(writer, "    movq {d}(%rbp), %rax", .{func.slotOffset(name)});
                } else if (func.var_offsets.contains(name))
                    try encoder.line(writer, "    leaq {d}(%rbp), %rax", .{func.slotOffset(name)})
                else
                    try encoder.line(writer, "    leaq {s}(%rip), %rax", .{name});
                try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
                try func.heap_vars.put(dest, {});
                continue;
            }
            // InstKind.raw_cast: `dest = *src` — bit-preserving copy into the
            // raw pointer domain (interp/interpreter_execfunction.zig:298 and
            // emit_wasm/opcodes.zig:530 treat it as a value copy). The result
            // is a pointer, so later `name+off` accesses dereference it.
            if (rhs.len > 0 and rhs[0] == '*') {
                const name = std.mem.trim(u8, rhs[1..], " \t");
                if (name.len == 0) return error.BadOp;
                try evalOperand(writer, func, parseOperand(name), "rax");
                try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
                try func.heap_vars.put(dest, {});
                continue;
            }
            // InstKind.assign: `dest = <single operand>` — immediate, variable,
            // float literal or a ^move (a plain copy in this backend).
            if (std.mem.indexOfScalar(u8, rhs, ' ') == null and rhs.len > 0 and
                rhs[0] != '&' and rhs[0] != '*')
            {
                var value_text = rhs;
                if (value_text[0] == '^') value_text = std.mem.trim(u8, value_text[1..], " \t");
                if (value_text.len == 0) return error.BadOp;
                try evalOperand(writer, func, parseOperand(value_text), "rax");
                try encoder.line(writer, "    movq %rax, {d}(%rbp)", .{func.slotOffset(dest)});
                // A pointer copy stays a pointer: `v = tmp` where tmp holds
                // a heap address must keep `v+off` dereferencing it.
                if (func.heap_vars.contains(value_text)) try func.heap_vars.put(dest, {});
                continue;
            }
            const space = std.mem.indexOfScalar(u8, rhs, ' ') orelse return error.BadOp;
            const op_name = rhs[0..space];
            const args = try splitOperandList(rhs[space + 1 ..], func.var_offsets.allocator);
            // SEG94: cmp/test fusion. `c = cmp a,b; br c -> T,F` becomes
            // `cmpq b,a; jcc T; jmp F` — no setcc, movzbq, materialised
            // bool slot or cmpq $0. The jump uses the flags of the original
            // comparison, so the truth value is identical.
            if (opt_config.const_fold and isCompareOp(op_name) and args.items.len >= 2) {
                if (nextActiveLine(func, body_idx)) |nl| {
                    if (std.mem.startsWith(u8, nl, "br ")) {
                        const arrow = std.mem.indexOf(u8, nl, "->") orelse nl.len;
                        const cond = std.mem.trim(u8, nl[3..arrow], " \t");
                        if (std.mem.eql(u8, cond, dest)) {
                            const targets = try splitOperandList(nl[arrow + 2 ..], func.var_offsets.allocator);
                            defer targets.deinit();
                            if (targets.items.len >= 2) {
                                const uns = operandsUnsigned(func, args.items);
                                try evalOperand(writer, func, parseOperand(args.items[0]), "rax");
                                try evalOperand(writer, func, parseOperand(args.items[1]), "rcx");
                                try writer.writeAll("    cmpq %rcx, %rax\n");
                                try encoder.line(writer, "    {s} {s}_{s}", .{
                                    branchCond(op_name, uns).?,                func.name,
                                    std.mem.trim(u8, targets.items[0], " \t"),
                                });
                                try encoder.line(writer, "    jmp {s}_{s}", .{
                                    func.name, std.mem.trim(u8, targets.items[1], " \t"),
                                });
                                skip_next = true;
                                continue;
                            }
                        }
                    }
                }
            }
            try emitBinary(writer, func, dest, op_name, args.items);
            continue;
        }
        if (std.mem.startsWith(u8, line, "call ")) {
            try emitCall(writer, func, null, line[5..]);
            continue;
        }
        if (std.mem.startsWith(u8, line, "call_indirect ")) {
            try emitIndirectCall(writer, func, null, line[14..]);
            continue;
        }
        if (std.mem.startsWith(u8, line, "va_start") or
            std.mem.startsWith(u8, line, "va_arg") or
            std.mem.startsWith(u8, line, "va_end") or
            std.mem.startsWith(u8, line, "early_return ") or
            std.mem.startsWith(u8, line, "native "))
        {
            // Statement forms of variadic / early_return / native InstKinds:
            // flattened wire or annotation values with no standalone machine
            // effect. Their assignment forms are handled above.
            continue;
        }
        if (std.mem.startsWith(u8, line, "transfer ")) {
            // Ownership-transfer annotation: the preceding store already
            // moved the bytes; the Referee consumed the semantic fact.
            // Runtime no-op (interp/interpreter_execfunction.zig:328,
            // emit_c/linear.zig:442).
            continue;
        }
        if (std.mem.startsWith(u8, line, "fence ")) {
            try writer.writeAll("    mfence\n");
            continue;
        }
        if (std.mem.startsWith(u8, line, "panic_msg(")) {
            // panic_msg(code, ptr, len): write the message, then exit(code).
            // sa_std/core/panic/panic.sa:6, sa_core.sa:59.
            const close = std.mem.lastIndexOfScalar(u8, line, ')') orelse return error.BadPanic;
            const args = try splitOperandList(line[10..close], func.var_offsets.allocator);
            if (args.items.len < 3) return error.BadPanic;
            try evalOperand(writer, func, parseOperand(args.items[0]), "r10");
            try evalOperand(writer, func, parseOperand(args.items[1]), "rsi");
            try evalOperand(writer, func, parseOperand(args.items[2]), "rdx");
            try writer.writeAll("    movq $1, %rax\n    movq $1, %rdi\n    syscall\n");
            try writer.writeAll("    movq %r10, %rdi\n    movq $60, %rax\n    syscall\n");
            continue;
        }
        if (std.mem.startsWith(u8, line, "panic(")) {
            const close = std.mem.lastIndexOfScalar(u8, line, ')') orelse return error.BadPanic;
            const code = std.fmt.parseInt(i64, std.mem.trim(u8, line[6..close], " \t"), 10) catch 0;
            try encoder.line(writer, "    movq ${d}, %rdi", .{code});
            try writer.writeAll("    movq $60, %rax\n    syscall\n");
            continue;
        }
        std.debug.print("unsupported line: {s}\n", .{line});
        return error.UnsupportedLine;
    }
    if (func.body.items.len == 0 or !std.mem.startsWith(u8, stripComment(func.body.items[func.body.items.len - 1]), "return")) {
        try writer.writeAll("    leave\n    ret\n");
    }
}

/// Emit a `hex:\xNN\xNN...` byte literal (common/const_decl.zig:436) as
/// one `.byte` directive per byte.
fn emitHexBytes(writer: *std.Io.Writer, text: []const u8) !void {
    var i: usize = 0;
    while (i + 3 < text.len) : (i += 1) {
        if (text[i] != '\\' or (text[i + 1] != 'x' and text[i + 1] != 'X')) continue;
        if (i + 4 > text.len) continue;
        const b = std.fmt.parseInt(u8, text[i + 2 .. i + 4], 16) catch continue;
        try encoder.line(writer, "    .byte {d}", .{b});
        i += 3;
    }
}

fn vtableTargets(allocator: std.mem.Allocator, value: []const u8) !std.array_list.Managed([]const u8) {
    const open = std.mem.indexOfScalar(u8, value, '{') orelse return error.BadConst;
    const close = std.mem.lastIndexOfScalar(u8, value, '}') orelse return error.BadConst;
    if (close <= open) return error.BadConst;
    var targets = std.array_list.Managed([]const u8).init(allocator);
    var it = std.mem.splitScalar(u8, value[open + 1 .. close], ',');
    while (it.next()) |part| {
        const entry = std.mem.trim(u8, part, " \t");
        if (entry.len == 0) continue;
        const eq = std.mem.lastIndexOfScalar(u8, entry, '=') orelse return error.BadConst;
        const target = std.mem.trim(u8, entry[eq + 1 ..], " \t@");
        if (target.len == 0 or (!std.ascii.isAlphabetic(target[0]) and target[0] != '_')) return error.BadConst;
        try targets.append(target);
    }
    if (targets.items.len == 0) return error.BadConst;
    return targets;
}

const MacroDef = struct {
    params: std.array_list.Managed([]const u8),
    body: std.array_list.Managed([]const u8),
};

fn collectMacros(allocator: std.mem.Allocator, source: []const u8) !std.StringHashMap(MacroDef) {
    var macros = std.StringHashMap(MacroDef).init(allocator);
    var lines = std.mem.splitScalar(u8, source, '\n');
    var current_name: ?[]const u8 = null;
    var def: ?MacroDef = null;
    while (lines.next()) |raw| {
        const line = stripComment(raw);
        if (std.mem.startsWith(u8, line, "[MACRO]")) {
            const rest = std.mem.trim(u8, line["[MACRO]".len..], " \t");
            const space = std.mem.indexOfScalar(u8, rest, ' ') orelse rest.len;
            var params = std.array_list.Managed([]const u8).init(allocator);
            if (space < rest.len) {
                var it = std.mem.splitScalar(u8, rest[space..], ',');
                while (it.next()) |part| {
                    const param = std.mem.trim(u8, part, " \t");
                    if (param.len != 0) try params.append(param);
                }
            }
            def = .{
                .params = params,
                .body = std.array_list.Managed([]const u8).init(allocator),
            };
            current_name = std.mem.trim(u8, rest[0..space], " \t");
            continue;
        }
        if (std.mem.startsWith(u8, line, "[END_MACRO]")) {
            if (current_name) |name| {
                if (def) |d| try macros.put(name, d);
            }
            current_name = null;
            def = null;
            continue;
        }
        if (current_name != null and def != null) try def.?.body.append(raw);
    }
    // Built-in sa_std Vec macros. The `.sa` text keeps `EXPAND VEC_NEW` /
    // `VEC_PUSH` / `VEC_FREE` but the [MACRO] definitions live in sa_std
    // (collections/vec/vec.sa, reached via `@import`), which this backend
    // does not resolve — so an unexpanded EXPAND was silently skipped by
    // emitFunction (`expandDest != null` → continue), leaving the dest
    // uninitialized and the Vec code reading garbage (t100k vec_0_2:
    // `v = call @sa_vec_new()` never ran, `v+Vec_ptr` read a stack
    // address). Pre-seed the three macros the .sa actually uses, but only
    // when the source EXPANDs them: adding any macro flips emitSourceEx
    // into expandMacros, which swallows everything after an unterminated
    // [MACRO] block (the `%`-register test has one). An explicit [MACRO]
    // in the source still wins (addBuiltinMacro skips existing names).
    if (std.mem.indexOf(u8, source, "EXPAND VEC_NEW") != null)
        try addBuiltinMacro(allocator, &macros, "VEC_NEW", &[_][]const u8{"%out_vec"}, &[_][]const u8{"    %out_vec = call @sa_vec_new()"});
    if (std.mem.indexOf(u8, source, "EXPAND VEC_PUSH") != null)
        try addBuiltinMacro(allocator, &macros, "VEC_PUSH", &[_][]const u8{ "%vec_reg", "%value", "%elem_size" }, &[_][]const u8{"    %vec_reg = call @sa_vec_push(^%vec_reg, %value, %elem_size)"});
    if (std.mem.indexOf(u8, source, "EXPAND VEC_FREE") != null)
        try addBuiltinMacro(allocator, &macros, "VEC_FREE", &[_][]const u8{"%vec_reg"}, &[_][]const u8{"    call @sa_vec_free(^%vec_reg)"});
    // Same import blindness for the thread facade: `@import "sa_std/thread.sa"`
    // defines THREAD_SPAWN / THREAD_JOIN_STATUS / THREAD_DROP, but this
    // backend never resolves imports, so the EXPAND lines were dropped by
    // emitFunction and their outputs read uninitialised stack slots (rc=17
    // panic in the spawn42 shape). Mirror the sa_std bodies here; callers
    // already pass `*cell` for the out pointer, which parseOperand lowers to
    // the pointer value in the slot.
    if (std.mem.indexOf(u8, source, "EXPAND THREAD_SPAWN ") != null)
        try addBuiltinMacro(allocator, &macros, "THREAD_SPAWN", &[_][]const u8{ "%out_handle", "%entry_ptr", "%arg_ptr" }, &[_][]const u8{"    %out_handle = call @pthread_spawn(%entry_ptr, %arg_ptr)"});
    if (std.mem.indexOf(u8, source, "EXPAND THREAD_JOIN_STATUS ") != null)
        try addBuiltinMacro(allocator, &macros, "THREAD_JOIN_STATUS", &[_][]const u8{ "%out_status", "%handle", "%out_ptr" }, &[_][]const u8{"    %out_status = call @sa_pthread_join(%handle, %out_ptr)"});
    if (std.mem.indexOf(u8, source, "EXPAND THREAD_DROP ") != null)
        try addBuiltinMacro(allocator, &macros, "THREAD_DROP", &[_][]const u8{"%handle"}, &[_][]const u8{"    call @pthread_drop(%handle)"});
    return macros;
}

fn addBuiltinMacro(allocator: std.mem.Allocator, macros: *std.StringHashMap(MacroDef), name: []const u8, params: []const []const u8, body: []const []const u8) !void {
    if (macros.contains(name)) return;
    var ps = std.array_list.Managed([]const u8).init(allocator);
    for (params) |p| try ps.append(p);
    var bs = std.array_list.Managed([]const u8).init(allocator);
    for (body) |b| try bs.append(b);
    try macros.put(name, .{ .params = ps, .body = bs });
}

fn replaceWord(allocator: std.mem.Allocator, line: []const u8, from: []const u8, to: []const u8) ![]const u8 {
    if (from.len == 0) return line;
    var out = std.array_list.Managed(u8).init(allocator);
    var i: usize = 0;
    while (i < line.len) {
        // A macro parameter token starts with '%' and may directly follow an
        // identifier underscore (e.g. `HEAD_%out_len`); the '%' is its own
        // boundary, so do not require a preceding non-word character.
        const before_ok = (from.len != 0 and from[0] == '%') or
            i == 0 or (!std.ascii.isAlphanumeric(line[i - 1]) and line[i - 1] != '_');
        const end = i + from.len;
        if (end > line.len) {
            try out.append(line[i]);
            i += 1;
            continue;
        }
        const after_ok = end == line.len or !std.ascii.isAlphanumeric(line[end]) and line[end] != '_';
        if (before_ok and after_ok and std.mem.eql(u8, line[i..end], from)) {
            try out.appendSlice(to);
            i = end;
        } else {
            try out.append(line[i]);
            i += 1;
        }
    }
    return out.items;
}

fn expandMacros(allocator: std.mem.Allocator, source: []const u8, macros: *std.StringHashMap(MacroDef), seq: *usize) ![]const u8 {
    var out = std.array_list.Managed(u8).init(allocator);
    var lines = std.mem.splitScalar(u8, source, '\n');
    var in_macro = false;
    while (lines.next()) |raw| {
        const line = stripComment(raw);
        // The definition body lives in `macros` already; emitting it verbatim
        // would leak its `%param` labels into GNU as (sa_std btree/hashmap/...).
        if (std.mem.startsWith(u8, line, "[MACRO]")) {
            in_macro = true;
            continue;
        }
        if (std.mem.startsWith(u8, line, "[END_MACRO]")) {
            in_macro = false;
            continue;
        }
        if (in_macro) continue;
        if (std.mem.startsWith(u8, line, "EXPAND ")) {
            const rest = std.mem.trim(u8, line["EXPAND ".len..], " \t");
            const space = std.mem.indexOfScalar(u8, rest, ' ') orelse rest.len;
            const name = rest[0..space];
            if (macros.get(name)) |def| {
                const args = if (space < rest.len) try splitOperandList(rest[space + 1 ..], allocator) else std.array_list.Managed([]const u8).init(allocator);
                const id = seq.*;
                seq.* += 1;
                var labels = std.array_list.Managed([]const u8).init(allocator);
                for (def.body.items) |body| {
                    const b = std.mem.trim(u8, body, " \t");
                    if (std.mem.endsWith(u8, b, ":")) try labels.append(std.mem.trimEnd(u8, b, ":"));
                }
                for (def.body.items) |body| {
                    var text: []const u8 = body;
                    for (def.params.items, 0..) |param, i| {
                        const arg = if (i < args.items.len) args.items[i] else "";
                        text = try replaceWord(allocator, text, param, arg);
                    }
                    for (labels.items) |raw_label| {
                        // The hygiene key must be the parameter-substituted
                        // label, otherwise `%out_len` never matches the body
                        // and the unique name itself leaks the '%' into GNU as.
                        var label = raw_label;
                        for (def.params.items, 0..) |param, i| {
                            const arg = if (i < args.items.len) args.items[i] else "";
                            label = try replaceWord(allocator, label, param, arg);
                        }
                        const unique = try std.fmt.allocPrint(allocator, "{s}_{d}_{s}", .{ name, id, label });
                        text = try replaceWord(allocator, text, label, unique);
                    }
                    try out.appendSlice(text);
                    try out.append('\n');
                }
                continue;
            }
        }
        try out.appendSlice(raw);
        try out.append('\n');
    }
    return out.items;
}

/// Emit GNU as (AT&T syntax) x86-64 assembly for the supported SA subset.
/// Mirrors src/emit_wasm/mod.zig: a small text emitter with no backend deps.
/// `#def NAME = LITERAL` (ebnf_cn.md:18) is a preprocessor constant. Collect
/// the declarations, drop their lines and substitute them word-wise.
fn collectDefs(allocator: std.mem.Allocator, source: []const u8) !std.StringHashMap([]const u8) {
    var defs = std.StringHashMap([]const u8).init(allocator);
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |raw| {
        const line = stripComment(raw);
        if (!std.mem.startsWith(u8, line, "#def ")) continue;
        const rest = std.mem.trim(u8, line[5..], " \t");
        const eq = std.mem.indexOfScalar(u8, rest, '=') orelse continue;
        const name = std.mem.trim(u8, rest[0..eq], " \t");
        const value = std.mem.trim(u8, rest[eq + 1 ..], " \t");
        if (name.len != 0 and value.len != 0) try defs.put(name, value);
    }
    return defs;
}

fn expandDefs(allocator: std.mem.Allocator, source: []const u8, defs: *std.StringHashMap([]const u8)) ![]const u8 {
    var out = std.array_list.Managed(u8).init(allocator);
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |raw| {
        if (std.mem.startsWith(u8, stripComment(raw), "#def ")) continue;
        var text: []const u8 = raw;
        var it = defs.iterator();
        while (it.next()) |entry| text = try replaceWord(allocator, text, entry.key_ptr.*, entry.value_ptr.*);
        try out.appendSlice(text);
        try out.append('\n');
    }
    return out.items;
}

/// Default entry behavior: emit the `.global _start / call main` stub so a
/// single module links as a standalone static executable (T2–T5 harness).
pub fn emitSource(allocator: std.mem.Allocator, source: []const u8, writer: *std.Io.Writer) !void {
    return emitSourceWithOpts(allocator, source, writer, true, .{});
}

/// Link-model variant. When `emit_start` is false the `_start` stub is omitted
/// so several module objects can be linked together with a single entry stub
/// (see experiments/asm_exp/link_model.py). Function labels and `@export`
/// symbols keep their normal global visibility.
pub fn emitSourceEx(allocator: std.mem.Allocator, source: []const u8, writer: *std.Io.Writer, emit_start: bool) !void {
    return emitSourceWithOpts(allocator, source, writer, emit_start, .{});
}

/// CB 57 entry point. With `opts.enabled == false` this emits through the
/// original writer with every pass off, byte-for-byte identical to the
/// pre-change backend. With it on, a streaming peephole filter sits between
/// the emitter and `writer`; all decisions stay within one function.
pub fn emitSourceWithOpts(
    allocator: std.mem.Allocator,
    source: []const u8,
    writer: *std.Io.Writer,
    emit_start: bool,
    opts: peephole.Options,
) !void {
    opt_config = .{
        .enabled = opts.enabled,
        // SEG94 step (a): the CB 57 passes run on the MIR-backed default
        // path too. `.enabled` only selects the streaming text filter
        // (`basic`). The legacy `.{}` wrappers keep every pass off; the CLI
        // sets `mir_basic_passes` for `roundtrip` and `basic`.
        .redundant_mov = opts.mir_basic_passes or (opts.enabled and opts.redundant_mov),
        .store_load = opts.mir_basic_passes or (opts.enabled and opts.store_load),
        .dead_jmp = opts.mir_basic_passes or (opts.enabled and opts.dead_jmp),
        .reload = opts.mir_basic_passes or (opts.enabled and opts.reload),
        .const_fold = opts.mir_basic_passes or (opts.enabled and opts.const_fold),
        .emitter_roundtrip = opts.emitter_roundtrip,
    };
    if (!opts.enabled) {
        try emitSourceInner(allocator, source, writer, emit_start, null);
        return;
    }
    var filter = try peephole.Filter.init(allocator, writer, opt_config);
    defer filter.deinit();
    try emitSourceInner(allocator, source, filter.writer(), emit_start, &filter.forwarding);
    try filter.finish();
}

/// Collect labels whose entire body is one unconditional `jmp`. These are the
/// only forwarding targets the peephole layer is allowed to thread through:
/// the source-level scan keeps targets inside the same function and never
/// depends on emitted labels from a different unit.
fn buildForwardingMap(funcs: []const Func, map: *std.StringHashMap([]const u8)) !void {
    for (funcs) |func| {
        var i: usize = 0;
        while (i + 1 < func.body.items.len) : (i += 1) {
            const line = stripComment(func.body.items[i]);
            if (line.len == 0 or line[line.len - 1] != ':') continue;
            const next = stripComment(func.body.items[i + 1]);
            if (!std.mem.startsWith(u8, next, "jmp")) continue;
            // The jmp must be the whole block: a following source label (or
            // the end of the function) closes it.
            const target_name = std.mem.trim(u8, next[3..], " \t");
            if (target_name.len == 0) continue;
            const label = std.mem.trimEnd(u8, line, ":");
            const key = try std.fmt.allocPrint(map.allocator, "{s}_{s}", .{ func.name, label });
            const value = try std.fmt.allocPrint(map.allocator, "{s}_{s}", .{ func.name, target_name });
            try map.put(key, value);
        }
    }
}

fn emitSourceInner(allocator: std.mem.Allocator, source: []const u8, writer: *std.Io.Writer, emit_start: bool, forwarding: ?*std.StringHashMap([]const u8)) !void {
    var macros = try collectMacros(allocator, source);
    var seq: usize = 0;
    const expanded_source = if (macros.count() == 0) source else try expandMacros(allocator, source, &macros, &seq);
    var defs = try collectDefs(allocator, expanded_source);
    // Numeric @const declarations are preprocessor constants too: make their
    // symbol usable in operand position (symmetric with the .quad emission).
    var const_lines = std.mem.splitScalar(u8, expanded_source, '\n');
    while (const_lines.next()) |raw| {
        const l = stripComment(raw);
        if (!isConstDecl(l)) continue;
        const eq = std.mem.indexOfScalar(u8, l, '=') orelse continue;
        var name = std.mem.trim(u8, l[6..eq], " \t");
        if (std.mem.indexOfScalar(u8, name, ':')) |c| name = std.mem.trim(u8, name[0..c], " \t");
        const value = std.mem.trim(u8, l[eq + 1 ..], " \t");
        if (std.fmt.parseInt(i64, value, 10)) |_| try defs.put(name, value) else |_| {}
    }
    const final_source = if (defs.count() == 0) expanded_source else try expandDefs(allocator, expanded_source, &defs);
    ra_emission_allowed = emit_start;
    const funcs = try parseFuncs(allocator, final_source);
    if (forwarding) |map| try buildForwardingMap(funcs.items, map);
    try writer.writeAll("    .text\n");
    var lines = std.mem.splitScalar(u8, final_source, '\n');
    while (lines.next()) |raw| {
        const line = stripComment(raw);
        if (!isConstDecl(line)) continue;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse return error.BadConst;
        var name = std.mem.trim(u8, line[6..eq], " \t");
        if (std.mem.indexOfScalar(u8, name, ':')) |colon| name = std.mem.trim(u8, name[0..colon], " \t");
        if (name.len == 0) return error.BadConst;
        const value = std.mem.trim(u8, line[eq + 1 ..], " \t");
        try writer.writeAll("    .section .rodata\n");
        try encoder.label(writer, name);
        if (std.mem.startsWith(u8, value, "vtable")) {
            const targets = try vtableTargets(allocator, value);
            for (targets.items) |target| try encoder.line(writer, "    .quad {s}", .{target});
        } else if (std.mem.startsWith(u8, value, "struct")) {
            // struct { field: SIZE = hex:\xNN..., ... } — concatenate the
            // field bytes in declaration order (rosetta 29_const_data).
            var seg_it = std.mem.splitScalar(u8, value, ',');
            while (seg_it.next()) |seg| {
                if (std.mem.indexOf(u8, seg, "hex:")) |hi| try emitHexBytes(writer, seg[hi + 4 ..]);
            }
        } else if (std.mem.startsWith(u8, value, "repeat:")) {
            // repeat:N of 0xXX (docs/whitepaper.md:147).
            const rest = value[7..];
            const of = std.mem.indexOf(u8, rest, " of ") orelse return error.BadConst;
            const n = std.fmt.parseInt(usize, std.mem.trim(u8, rest[0..of], " \t"), 10) catch 0;
            const btext = std.mem.trim(u8, rest[of + 4 ..], " \t");
            const b: u8 = if (std.mem.startsWith(u8, btext, "0x"))
                (std.fmt.parseInt(u8, btext[2..], 16) catch 0)
            else
                (std.fmt.parseInt(u8, btext, 10) catch 0);
            for (0..n) |_| try encoder.line(writer, "    .byte {d}", .{b});
        } else if (std.mem.startsWith(u8, value, "hex:")) {
            try emitHexBytes(writer, value[4..]);
        } else if (std.mem.indexOfScalar(u8, value, '"')) |quote| {
            const last = std.mem.lastIndexOfScalar(u8, value, '"') orelse return error.BadConst;
            try encoder.asciiBytes(writer, value[quote + 1 .. last]);
        } else if (std.mem.startsWith(u8, value, "bytes:[")) {
            // Tolerant fallback for a byte-list literal: emit one .byte per item.
            const close = std.mem.lastIndexOfScalar(u8, value, ']') orelse return error.BadConst;
            var it = std.mem.splitScalar(u8, value["bytes:[".len..close], ',');
            while (it.next()) |part| {
                const b = std.fmt.parseInt(i64, std.mem.trim(u8, part, " \t"), 10) catch 0;
                try encoder.line(writer, "    .byte {d}", .{b});
            }
        } else {
            const n = std.fmt.parseInt(i64, value, 10) catch return error.BadConst;
            try encoder.line(writer, "    .quad {d}", .{n});
        }
        try writer.writeAll("    .text\n");
    }
    try writer.writeAll("    .section .text\n");
    if (emit_start)
        try writer.writeAll(".global _start\n_start:\n    call main\n    movl %eax, %edi\n    movq $60, %rax\n    syscall\n");
    // Cross-link-unit visibility: `@export` labels are the module ABI and
    // `main` must override the weak entry stub in a multi-object link.
    // All helper labels (including `main_L_*`) stay local on purpose.
    for (funcs.items) |*func| {
        if (func.exported or std.mem.eql(u8, func.name, "main"))
            try writer.print("    .global {s}\n", .{func.name});
    }
    for (funcs.items) |*func| {
        if (std.mem.eql(u8, func.name, "sa_print_i64")) continue;
        try emitFunction(writer, func);
    }
    // Bump-heap size: 8 MiB = next power of two above the largest single
    // program demand across all asm corpora (7 MiB, peer_b64nbig.sa).
    try writer.writeAll(
        \\    .lcomm __pi_buf, 32
        \\    .lcomm __sa_heap, 8388608
        \\    .lcomm __sa_heap_off, 8
        \\    .lcomm __sa_fallible_buf, 16
        \\    .text
        \\__sa_print_i64:
        \\    pushq %rbp
        \\    movq %rsp, %rbp
        \\    subq $96, %rsp
        \\    movq %rdi, -8(%rbp)
        \\    movq $0, -16(%rbp)
        \\    movq $0, -24(%rbp)
        \\    testq %rdi, %rdi
        \\    jns .Lpi_pos
        \\    negq %rdi
        \\    movq %rdi, -8(%rbp)
        \\    movq $1, -24(%rbp)
        \\.Lpi_pos:
        \\    leaq -80(%rbp), %r9
        \\.Lpi_digit:
        \\    movq -8(%rbp), %rax
        \\    testq %rax, %rax
        \\    jz .Lpi_reverse
        \\    xorq %rdx, %rdx
        \\    movq $10, %r8
        \\    divq %r8
        \\    movq %rax, -8(%rbp)
        \\    addq $48, %rdx
        \\    movq -16(%rbp), %rcx
        \\    movb %dl, (%r9,%rcx,1)
        \\    addq $1, %rcx
        \\    movq %rcx, -16(%rbp)
        \\    jmp .Lpi_digit
        \\.Lpi_reverse:
        \\    cmpq $0, -16(%rbp)
        \\    jne .Lpi_out
        \\    movb $48, (%r9)
        \\    movq $1, -16(%rbp)
        \\.Lpi_out:
        \\    leaq __pi_buf(%rip), %rdi
        \\    movq $0, -32(%rbp)
        \\    cmpq $0, -24(%rbp)
        \\    je .Lpi_loop
        \\    movb $45, (%rdi)
        \\    addq $1, %rdi
        \\    movq $1, -32(%rbp)
        \\.Lpi_loop:
        \\    movq -16(%rbp), %rcx
        \\    testq %rcx, %rcx
        \\    jz .Lpi_write
        \\.Lpi_copy:
        \\    subq $1, %rcx
        \\    movb (%r9,%rcx,1), %dl
        \\    movb %dl, (%rdi)
        \\    addq $1, %rdi
        \\    addq $1, -32(%rbp)
        \\    testq %rcx, %rcx
        \\    jnz .Lpi_copy
        \\.Lpi_write:
        \\    movq $1, %rax
        \\    movq $1, %rdi
        \\    leaq __pi_buf(%rip), %rsi
        \\    movq -32(%rbp), %rdx
        \\    syscall
        \\    leave
        \\    ret
        \\
    );
}

test "emits a minimal integer program" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    a = add 7, 5
        \\    return a
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    try std.testing.expect(std.mem.indexOf(u8, aw.writer.buffered(), "addq %rcx, %rax") != null);
    try std.testing.expect(std.mem.indexOf(u8, aw.writer.buffered(), "_start:") != null);
}

test "treats % registers as slots and strips % from symbol addresses" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@const NL = utf8:"\n"
        \\@main() -> i32:
        \\L_ENTRY:
        \\    [MACRO] FILL %dst, %val
        \\    %tmp_0 = add 7, 5
        \\    !%tmp_0
        \\    call @sa_print_bytes(&%NL, 1)
        \\    return %tmp_0
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "leaq NL(%rip), %rsi") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "%tmp_0") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "[MACRO]") == null);
}

test "ignores EXPAND macro-prefix calls but reserves their dest slot" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    EXPAND FAKE_ADD tmp_0, 7, 5
        \\    tmp_1 = add tmp_0, 1
        \\    !tmp_0
        \\    return tmp_1
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "EXPAND") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "FAKE_ADD") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "addq %rcx, %rax") != null);
}

test "ignores !tmp release and bare ^tmp move markers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    tmp_0 = add 7, 5
        \\    !tmp_0
        \\    ^tmp_0
        \\    return tmp_0
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "!tmp") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "^tmp") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "addq %rcx, %rax") != null);
}

test "emits vtable @const as a rodata function-pointer array" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@const SLA_FNPTR_VT_barrier_worker = vtable { call = @sla__barrier_worker }
        \\@const SLA_FNPTR_VT_pair = vtable { call = @one, drop = @two }
        \\@one() -> i32:
        \\L_ENTRY:
        \\    return 1
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "SLA_FNPTR_VT_barrier_worker:\n    .quad sla__barrier_worker\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "SLA_FNPTR_VT_pair:\n    .quad one\n    .quad two\n") != null);
}

test "emits recursive self-call with function-scoped branch labels" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@fact(n: i64) -> i64:
        \\L_ENTRY:
        \\    base = sle n, 1
        \\    br base -> L_BASE, L_REC
        \\L_BASE:
        \\    return 1
        \\L_REC:
        \\    n1 = sub n, 1
        \\    rest = call @fact(n1)
        \\    r = mul n, rest
        \\    return r
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "fact:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "jne fact_L_BASE\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "jmp fact_L_REC\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "call fact\n") != null);
}

test "emits nested loops with distinct function-scoped label pairs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    jmp L_OUTER_COND
        \\L_OUTER_COND:
        \\    more = sle 1, 3
        \\    br more -> L_INNER_COND, L_DONE
        \\L_INNER_COND:
        \\    jmp L_INNER_COND
        \\L_DONE:
        \\    return 60
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "main_L_OUTER_COND:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "main_L_INNER_COND:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "jmp main_L_INNER_COND\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "jmp main_L_DONE\n") != null);
}

// SEG86 regression helpers: read a stack-slot number out of emitted text.
fn slotAfterAsmAnchor(text: []const u8, anchor: []const u8, marker: []const u8) ?[]const u8 {
    const at = std.mem.indexOf(u8, text, anchor) orelse return null;
    const tail = text[at + anchor.len ..];
    const m = std.mem.indexOf(u8, tail, marker) orelse return null;
    const start = m + marker.len;
    const end = std.mem.indexOf(u8, tail[start..], "(%rbp)") orelse return null;
    if (end == 0) return null;
    return tail[start .. start + end];
}

/// Slot reloaded into %rcx immediately before the loop-header `cmpq`.
fn slotReloadedBeforeCmp(text: []const u8) ?[]const u8 {
    const cmp = std.mem.indexOf(u8, text, "(%rbp), %rcx\n    cmpq %rcx, %rax") orelse return null;
    const prefix = text[0..cmp];
    const m = std.mem.lastIndexOf(u8, prefix, "movq -") orelse return null;
    return prefix[m + "movq -".len .. cmp];
}

test "SEG86: slot reuse keeps a loop-invariant value across a back-edge" {
    // Flattened form of the pinned CVI minim
    // (25027:/media/vdb/xiaomao-cvi/minim_reuse_backedge.sa): `n` is defined
    // in L_ENTRY and read in L_HEAD on EVERY iteration, while `t` is a
    // loop-body temporary. Before SEG86, roundtrip/basic gave both the same
    // slot (-8), so the second iteration read the clobbered value and the
    // program printed 1 instead of 100.
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    n = add 0, 100
        \\    i_slot = stack_alloc 8
        \\    s_slot = stack_alloc 8
        \\    store i_slot+0, 0 as i64
        \\    store s_slot+0, 0 as i64
        \\    jmp L_HEAD
        \\L_HEAD:
        \\    i = load i_slot+0 as i64
        \\    more = slt i, n
        \\    br more -> L_BODY, L_END
        \\L_BODY:
        \\    t = mul i, 3
        \\    s = load s_slot+0 as i64
        \\    s2 = add s, t
        \\    store s_slot+0, s2 as i64
        \\    i_next = add i, 1
        \\    store i_slot+0, i_next as i64
        \\    jmp L_HEAD
        \\L_END:
        \\    i2 = load i_slot+0 as i64
        \\    return i2
        \\
    ;
    const tiers = [_]peephole.Options{
        .{}, // off
        .{ .emitter_roundtrip = true }, // roundtrip
        .{ // basic
            .enabled = true,
            .redundant_mov = true,
            .store_load = true,
            .dead_jmp = true,
            .reload = true,
            .const_fold = true,
            .emitter_roundtrip = true,
        },
    };
    for (tiers) |opts| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const allocator = arena.allocator();
        var aw: std.Io.Writer.Allocating = .init(allocator);
        defer aw.deinit();
        try emitSourceWithOpts(allocator, src, &aw.writer, false, opts);
        const out = aw.writer.buffered();
        const invariant = slotReloadedBeforeCmp(out) orelse return error.TestUnexpectedResult;
        // SEG94: mul-by-3 may now select `leaq (%rax,%rax,2)`; the slot
        // identity assertion is about the body temp, not the ALU form.
        const body_temp = slotAfterAsmAnchor(out, "imulq %rcx, %rax", "movq %rax, -") orelse
            slotAfterAsmAnchor(out, "leaq (%rax,%rax,2), %rax", "movq %rax, -") orelse
            return error.TestUnexpectedResult;
        try std.testing.expect(!std.mem.eql(u8, invariant, body_temp));
    }
}

test "emits a multi-function chain with independent frames" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@leaf(v: i64) -> i64:
        \\L_ENTRY:
        \\    r = sub v, 5
        \\    return r
        \\
        \\@mid(v: i64) -> i64:
        \\L_ENTRY:
        \\    slot = stack_alloc 8
        \\    store slot+0, v as i64
        \\    loaded = load slot+0 as i64
        \\    w = call @leaf(loaded)
        \\    return w
        \\
        \\@main() -> i32:
        \\L_ENTRY:
        \\    r = call @mid(22)
        \\    return r
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "leaf:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "mid:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "call leaf\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "call mid\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movl %edi, ") == null); // i64 params keep 64-bit stores
}

test "stack_alloc reserves the declared size and array offsets stay below rbp" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    arr = stack_alloc 32
        \\    store arr+0, 3 as i64
        \\    store arr+24, 11 as i64
        \\    last = load arr+24 as i64
        \\    return last
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "subq $48, %rsp") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movq $3, %rax\n    movq %rax, -32(%rbp)") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movq $11, %rax\n    movq %rax, -8(%rbp)") != null);
}

test "emits the full integer op and comparison families" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    a = add 20, 3
        \\    b = sub a, 5
        \\    c = mul b, 2
        \\    d = and c, 21
        \\    e = or d, 8
        \\    f = xor e, 5
        \\    g = sdiv f, 3
        \\    h = udiv 40, 6
        \\    i = srem 17, 5
        \\    j = urem 19, 7
        \\    k = shl j, 1
        \\    m = neg k
        \\    n = not m
        \\    c1 = eq 7, 7
        \\    c2 = ne 7, 7
        \\    c3 = slt -1, 0
        \\    c4 = sle 5, 5
        \\    c5 = sgt 6, 9
        \\    c6 = sge 6, 6
        \\    c7 = ult -1, 1
        \\    c8 = ule -1, -1
        \\    c9 = ugt 9, 2
        \\    c10 = uge 2, 2
        \\    return n
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    const needles = [_][]const u8{
        "addq %rcx, %rax", "subq %rcx, %rax", "imulq %rcx, %rax",
        "andq %rcx, %rax", "orq %rcx, %rax",  "xorq %rcx, %rax",
        "idivq %rcx",      "divq %rcx",       "shlq %cl, %rax",
        "negq %rax",       "notq %rax",       "sete %al",
        "setne %al",       "setl %al",        "setle %al",
        "setg %al",        "setge %al",       "setb %al",
        "setbe %al",       "seta %al",        "setae %al",
    };
    for (needles) |needle|
        try std.testing.expect(std.mem.indexOf(u8, out, needle) != null);
}

test "emits atomic min/max as a locked cmpxchg retry loop" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    s = stack_alloc 8
        \\    a = atomic_rmw_min s+0, 3 as i64 acq_rel
        \\    b = atomic_rmw_umax s+0, 9 as i64 acq_rel
        \\    return a
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.count(u8, out, "lock cmpxchgq %rcx, ") == 2);
    try std.testing.expect(std.mem.indexOf(u8, out, "main_rmw_0_loop:\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "main_rmw_1_retry:\n") != null);
}

test "emits fptrunc rounding and all fcmp predicates" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    b = sitofp 16777217 as f64
        \\    n = fptrunc b as f32
        \\    e = fcmp_eq b, n
        \\    ne = fcmp_ne b, n
        \\    le = fcmp_le b, n
        \\    ge = fcmp_ge b, n
        \\    return ne
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    const needles = [_][]const u8{ "cvtsd2ss %xmm0, %xmm0", "cvtss2sd %xmm0, %xmm0", "sete %al", "setne %al", "setbe %al", "setae %al" };
    for (needles) |needle|
        try std.testing.expect(std.mem.indexOf(u8, out, needle) != null);
}

test "emits uitofp with high-bit handling" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    big = 18446744073709551615 as u64
        \\    f = uitofp big as f64
        \\    return 0
        \\
    ;
    var aw: std.Io.Writer.Allocating = .init(arena.allocator());
    defer aw.deinit();
    try emitSource(arena.allocator(), src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "shrq $1, %rcx") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "addsd %xmm0, %xmm0") != null);
}

test "parses full-width u64 immediates" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    m = 18446744073709551615 as u64
        \\    return 0
        \\
    ;
    var aw: std.Io.Writer.Allocating = .init(arena.allocator());
    defer aw.deinit();
    try emitSource(arena.allocator(), src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "movq $-1, %rax") != null);
}

test "expands hygiene macros and dereferences heap pointer targets" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\[MACRO] CSTRING_LEN %out, %buf
        \\    %out = add 0, 0
        \\L_SCAN:
        \\    _p = ptr_add %buf, %out
        \\    _b = load _p+0 as i32
        \\    br _b -> L_DONE, L_NEXT
        \\L_NEXT:
        \\    %out = add %out, 1
        \\    jmp L_SCAN
        \\L_DONE:
        \\[END_MACRO]
        \\@main() -> i32:
        \\L_ENTRY:
        \\    buf = alloc 8
        \\    store buf+0, 104 as i32
        \\    EXPAND CSTRING_LEN len, buf
        \\    return len
        \\
    ;
    var aw: std.Io.Writer.Allocating = .init(arena.allocator());
    defer aw.deinit();
    try emitSource(arena.allocator(), src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "main_CSTRING_LEN_0_L_SCAN:") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "jmp main_CSTRING_LEN_0_L_SCAN") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movl %eax, (%r10)") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movslq (%r10), %rax") != null);
}

test "emits string Slice macros from rosetta 15" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\@const WORD = utf8:"rust"
        \\@main() -> i32:
        \\L_ENTRY:
        \\    word = alloc Slice_SIZE
        \\    EXPAND STR_FROM_CONST word, WORD, 4
        \\    EXPAND SLICE_GET_LEN len, word
        \\    return len
        \\
    ;
    var aw: std.Io.Writer.Allocating = .init(arena.allocator());
    defer aw.deinit();
    try emitSource(arena.allocator(), src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "leaq WORD(%rip), %rax") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movq $4, 8(%r10)") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movq 8(%r10), %rax") != null);
}

test "emits sitofp f32 with float32 rounding" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    v = 7 as i32
        \\    f = sitofp v as f32
        \\    b = bitcast f as i32
        \\    return b
        \\
    ;
    var aw: std.Io.Writer.Allocating = .init(arena.allocator());
    defer aw.deinit();
    try emitSource(arena.allocator(), src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "cvtsi2sdq %rax, %xmm0\n    cvtsd2ss %xmm0, %xmm0\n    cvtss2sd %xmm0, %xmm0") != null);
}

test "emits width-aware f32 bitcasts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    bits = 1065353216 as i32
        \\    f = bitcast bits as f32
        \\    back = bitcast f as i32
        \\    return back
        \\
    ;
    var aw: std.Io.Writer.Allocating = .init(arena.allocator());
    defer aw.deinit();
    try emitSource(arena.allocator(), src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "movd %eax, %xmm0\n    cvtss2sd %xmm0, %xmm0") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "cvtsd2ss %xmm0, %xmm0\n    movd %xmm0, %eax") != null);
}

test "emits fpext as a float-domain widen" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    half = 0.5 as f64
        \\    wide = fpext half as f64
        \\    return 0
        \\
    ;
    var aw: std.Io.Writer.Allocating = .init(arena.allocator());
    defer aw.deinit();
    try emitSource(arena.allocator(), src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "movq -8(%rbp), %xmm0\n    movq %xmm0, -16(%rbp)") != null);
}

test "emits logical and arithmetic right shifts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    a = 100 as i64
        \\    b = lshr a, 2
        \\    c = ashr -16, 2
        \\    d = shr 255, 4
        \\    return d
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "shrq %cl, %rax") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "sarq %cl, %rax") != null);
}

test "emits f64 ops through xmm registers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    a = fadd 1.5, 2.25
        \\    b = fsub 7.5, 2.0
        \\    c = fmul a, b
        \\    d = fdiv c, 2.0
        \\    e = fneg a
        \\    i = sitofp 3 as f64
        \\    j = fptosi d
        \\    eq = fcmp_eq a, d
        \\    lt = fcmp_lt e, a
        \\    gt = fcmp_gt c, b
        \\    return j
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    const needles = [_][]const u8{
        "addsd %xmm1, %xmm0",    "subsd %xmm1, %xmm0",   "mulsd %xmm1, %xmm0",
        "divsd %xmm1, %xmm0",    "xorps %xmm1, %xmm0",   "cvtsi2sdq %rax, %xmm0",
        "cvttsd2si %xmm0, %rax", "ucomisd %xmm1, %xmm0", "sete %al",
        "setb %al",              "seta %al",
    };
    for (needles) |needle|
        try std.testing.expect(std.mem.indexOf(u8, out, needle) != null);
}

test "emits fallible wire aggregate and ? payload unwrap" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@maybe(v: i64) -> i64!:
        \\L_ENTRY:
        \\    return v
        \\
        \\@main() -> i32:
        \\L_ENTRY:
        \\    r = call @maybe(7)
        \\    x = ? r
        \\    y = ?r
        \\    return x
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, ".lcomm __sa_fallible_buf, 16") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movq %rax, 8(%r10)") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movl %eax, 0(%r10)") != null);
    var count: usize = 0;
    var it = std.mem.splitSequence(u8, out, "movq 8(%rax), %rax");
    while (it.next()) |_| count += 1;
    try std.testing.expect(count == 3); // splitSequence yields prefix + 2 matches
}

test "emits atomic stores, locked RMW and two-result cmpxchg" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    s = stack_alloc 8
        \\    atomic_store s+0, 10 as i64 seq_cst
        \\    v = atomic_load s+0 as i64 acquire
        \\    old = atomic_rmw_add s+0, 5 as i64 acq_rel
        \\    prev, ok = cmpxchg s+0, 15, 99 as i64 seq_cst seq_cst
        \\    return v
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    const needles = [_][]const u8{
        "lock addq %rcx, ", "lock cmpxchgq %rcx, ", "sete %dl", "movzbq %dl, %rdx",
    };
    for (needles) |needle|
        try std.testing.expect(std.mem.indexOf(u8, out, needle) != null);
}

test "emits indirect calls through a function-pointer slot" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    f = bitcast &@inc as ptr
        \\    r = call_indirect f(41)
        \\    return r
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "leaq inc(%rip), %rax") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "call *%r10") != null);
}

test "emits pointer, take and cast forms" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    p0 = alloc 16
        \\    p1 = ptr_add p0, 8
        \\    b = bitcast p0 as u64
        \\    s = stack_alloc 8
        \\    store s+0, 5 as i64
        \\    v = take s+0
        \\    safe = assume_safe p0
        \\    view = assume_borrow p1
        \\    u = 4294967295 as u32
        \\    sx = inext u
        \\    zx = zext u
        \\    t = trunc 4294967297
        \\    return t
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    const needles = [_][]const u8{
        ".lcomm __sa_heap, 8388608",     "movq __sa_heap_off(%rip), %rax",
        "addq $16, __sa_heap_off(%rip)", "addq %rcx, %rax",
        "movq $0, ",                     "movslq %eax, %rax",
        "movl %eax, %eax",
    };
    for (needles) |needle|
        try std.testing.expect(std.mem.indexOf(u8, out, needle) != null);
}

test "DEF-ASM-PTRADD-STACKALLOC: ptr_add on a stack_alloc slot uses its frame address" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    h = stack_alloc 8
        \\    store h+0, 41 as u64
        \\    ho = ptr_add h, 0
        \\    v = load ho+0 as u64
        \\    r = trunc v as i32
        \\    return r
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    // The base of ptr_add must be the rbp-relative address of h's slot.
    // Loading the slot would yield 41 and the load would dereference 41.
    try std.testing.expect(std.mem.indexOf(u8, out, "leaq -8(%rbp), %rax\n    movq $0, %rcx\n    addq %rcx, %rax") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movq -8(%rbp), %rax\n    movq $0, %rcx\n    addq %rcx, %rax") == null);
}

test "DEF-ASM-PTRADD-STACKALLOC sibling: pointer-returning call value used by &dest" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    p = call @sa_std_multipart_buffer_data(7)
        \\    st = call @sa_std_multipart_parse(&p, 1, &CT, 1, &h)
        \\    return st
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    // sa_std_multipart_buffer_data returns a pointer: `&p` must pass the
    // pointer value, not the frame slot address of the slot holding it.
    try std.testing.expect(std.mem.indexOf(u8, out, "movq -8(%rbp), %rdi") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "leaq -8(%rbp), %rdi") == null);
}

test "emits br_null with null target first" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    p = 0 as i64
        \\    br_null p -> L_NULL, L_LIVE
        \\L_NULL:
        \\    return 1
        \\L_LIVE:
        \\    return 2
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "cmpq $0, %rax\n    je main_L_NULL\n    jmp main_L_LIVE\n") != null);
}

test "emits panic(code) as a direct exit syscall" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    panic(77)
        \\    return 0
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "movq $77, %rdi\n    movq $60, %rax\n    syscall\n") != null);
}

test "emits width-correct narrow stores and signed/unsigned loads" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    s = stack_alloc 32
        \\    store s+0, -1 as i8
        \\    a = load s+0 as i8
        \\    store s+1, 255 as u8
        \\    b = load s+1 as u8
        \\    store s+2, -2 as i16
        \\    c = load s+2 as i16
        \\    store s+4, 65535 as u16
        \\    d = load s+4 as u16
        \\    store s+8, -1 as i32
        \\    e = load s+8 as i32
        \\    store s+12, 4294967295 as u32
        \\    f = load s+12 as u32
        \\    store s+16, -7 as i64
        \\    g = load s+16 as i64
        \\    return g
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    const needles = [_][]const u8{
        "movb %al, -32(%rbp)",  "movsbq -32(%rbp), %rax",
        "movb %al, -31(%rbp)",  "movzbl -31(%rbp), %eax",
        "movw %ax, -30(%rbp)",  "movswq -30(%rbp), %rax",
        "movw %ax, -28(%rbp)",  "movzwq -28(%rbp), %rax",
        "movl %eax, -24(%rbp)", "movslq -24(%rbp), %rax",
        "movl %eax, -20(%rbp)", "movl -20(%rbp), %eax",
        "movq %rax, -16(%rbp)", "movq -16(%rbp), %rax",
    };
    for (needles) |needle|
        try std.testing.expect(std.mem.indexOf(u8, out, needle) != null);
    // itoa digit buffer must not overlap its length/flag/value slots.
    try std.testing.expect(std.mem.indexOf(u8, out, "subq $96, %rsp") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "leaq -80(%rbp), %r9") != null);
}

test "emits borrow of locals and global const symbols" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@const VT = vtable { f = @f }
        \\@f() -> i64:
        \\L_ENTRY:
        \\    return 1
        \\@main() -> i32:
        \\L_ENTRY:
        \\    x = 0
        \\    b = &x
        \\    t = &VT
        \\    return 0
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "leaq -8(%rbp), %rax") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "leaq VT(%rip), %rax") != null);
}

test "emits InstKind.assign single-operand copies" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    a = 42
        \\    b = a
        \\    c = ^b
        \\    d = -7
        \\    return c
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    const needles = [_][]const u8{
        "movq $42, %rax", "movq -8(%rbp), %rax", "movq $-7, %rax",
    };
    for (needles) |needle|
        try std.testing.expect(std.mem.indexOf(u8, out, needle) != null);
}

test "emits PTR_SCAN_U8 builtin as a vector scan with per-site labels" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    p = add 0, 0
        \\    n = add 0, 8
        \\    c = add 0, 34
        \\    out = add 0, 0
        \\    EXPAND PTR_SCAN_U8 out, p, c, n
        \\    EXPAND PTR_SCAN_U8 out, p, c, n
        \\    return out
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    // The closed builtin set must lower to the register-only scan loop,
    // not be silently skipped like an unexpanded macro (pre-SEG-78). The
    // vector compare and lane mask are the fast path; per-site labels keep
    // the two call sites independent.
    try std.testing.expect(std.mem.indexOf(u8, out, "movdqu (%rdi), %xmm0") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "pcmpeqb %xmm1, %xmm0") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "pmovmskb %xmm0, %eax") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "jz main_scan_0_miss") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "jz main_scan_1_miss") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "main_scan_1_vec:") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movq %r10, %rcx") != null);
    // SEG-83 additions: masked SSE2 tail and folded hit index.
    try std.testing.expect(std.mem.indexOf(u8, out, "cmpq $8, %rcx") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "shll %cl, %edx") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "subq %r8, %rdi") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "addq %rdi, %rax") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "main_scan_0_scalar_tail:") != null);
}

test "emits PTR_SCAN_U8_PAIR builtin as one vector scan with per-site labels" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    p = add 0, 0
        \\    n = add 0, 8
        \\    a = add 0, 34
        \\    b = add 0, 92
        \\    out = add 0, 0
        \\    EXPAND PTR_SCAN_U8_PAIR out, p, a, b, n
        \\    EXPAND PTR_SCAN_U8_PAIR out, p, a, b, n
        \\    return out
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, out, "pcmpeqb %xmm1, %xmm0") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "pcmpeqb %xmm2, %xmm3") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "por %xmm3, %xmm0") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "cmpb %r10b, (%rdi)") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "jz main_scanpair_0_miss") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "jz main_scanpair_1_miss") != null);
    // SEG-83 additions: masked SSE2 tail and folded hit index.
    try std.testing.expect(std.mem.indexOf(u8, out, "cmpq $8, %rcx") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "shll %cl, %edx") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "subq %r8, %rdi") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "addq %rdi, %rax") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "main_scanpair_0_scalar_tail:") != null);
}

test "emits PTR_SKIP_WS builtin as a register-only loop with per-site labels" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    p = add 0, 0
        \\    n = add 0, 8
        \\    s = add 0, 0
        \\    out = add 0, 0
        \\    EXPAND PTR_SKIP_WS out, p, n, s
        \\    EXPAND PTR_SKIP_WS out, p, n, s
        \\    return out
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    // SEG-79: the whitespace check must lower to a register-only byte loop,
    // not be silently skipped like an unexpanded macro. Both call sites get
    // their own labels so control flow never merges across expansions.
    try std.testing.expect(std.mem.indexOf(u8, out, "main_skipws_0_head:") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "main_skipws_1_head:") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movzbl (%rdi,%rax), %ecx") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "cmpq $32, %rcx") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "cmpq $13, %rcx") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "jae main_skipws_1_done") != null);
    // Whitespace bytes must be ORed: a match advances, a non-match ends.
    try std.testing.expect(std.mem.indexOf(u8, out, "je main_skipws_1_next") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "jmp main_skipws_1_done") != null);
}

test "emits PTR_WRITE_NODE builtin as one base computation and five stores" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    a = add 0, 0
        \\    i = add 0, 0
        \\    k = add 0, 1
        \\    v = add 0, 2
        \\    l = add 0, 3
        \\    key = add 0, 4
        \\    par = add 0, 5
        \\    out = add 0, 0
        \\    EXPAND PTR_WRITE_NODE out, a, i, k, v, l, key, par
        \\    return out
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();
    // One `idx*40` base, then five stores at 0/8/16/24/32; no per-field
    // pointer temporaries or materialised offsets (the pre-SEG-79 shape).
    try std.testing.expect(std.mem.indexOf(u8, out, "leaq (%rax,%rax,4), %rax") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "shlq $3, %rax") != null);
    for ([_][]const u8{ "movq %rax, 0(%r10)", "movq %rax, 8(%r10)", "movq %rax, 16(%r10)", "movq %rax, 24(%r10)", "movq %rax, 32(%r10)" }) |needle|
        try std.testing.expect(std.mem.indexOf(u8, out, needle) != null);
}

test "emits PTR_SCAN_U8_PAIR broadcast as VEX-encoded bytes with no EVEX prefix" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    p = add 0, 0
        \\    n = add 0, 8
        \\    a = add 0, 34
        \\    b = add 0, 92
        \\    out = add 0, 0
        \\    EXPAND PTR_SCAN_U8_PAIR out, p, a, b, n
        \\    return out
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();

    // A GPR->ymm `vpbroadcastb` is EVEX-only (0x62 prefix, AVX-512BW).
    // The emitted text must broadcast from the xmm registers instead.
    try std.testing.expect(std.mem.indexOf(u8, out, "vpbroadcastb %xmm1, %ymm1") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "vpbroadcastb %xmm2, %ymm2") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "vpbroadcastb %r9d, %ymm1") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "vpbroadcastb %r10d, %ymm2") == null);

    // Assemble exactly the broadcast lines the emitter produced and inspect
    // the .text bytes: EVEX starts with 0x62, VEX-128 starts with 0xc4.
    var asm_text: std.array_list.Managed(u8) = .init(allocator);
    try asm_text.appendSlice("    .text\n");
    var lines = std.mem.splitScalar(u8, out, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        const is_broadcast = std.mem.indexOf(u8, line, "vpbroadcastb") != null;
        const is_movd = std.mem.indexOf(u8, line, "vmovd %r9d, %xmm1") != null or
            std.mem.indexOf(u8, line, "vmovd %r10d, %xmm2") != null;
        if (!is_broadcast and !is_movd) continue;
        try asm_text.appendSlice(line);
        try asm_text.append('\n');
    }

    const tio = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    {
        var f = try tmp.dir.createFile(tio, "broadcast.s", .{ .truncate = true });
        defer f.close(tio);
        try f.writeStreamingAll(tio, asm_text.items);
    }
    const as_res = try std.process.run(allocator, tio, .{
        .argv = &.{ "as", "--64", "-o", "broadcast.o", "broadcast.s" },
        .cwd = .{ .dir = tmp.dir },
    });
    defer allocator.free(as_res.stdout);
    defer allocator.free(as_res.stderr);
    switch (as_res.term) {
        .exited => |code| if (code != 0) return error.AssembleFailed,
        else => return error.AssembleFailed,
    }

    const objcopy_res = try std.process.run(allocator, tio, .{
        .argv = &.{ "objcopy", "-O", "binary", "--only-section=.text", "broadcast.o", "broadcast.bin" },
        .cwd = .{ .dir = tmp.dir },
    });
    defer allocator.free(objcopy_res.stdout);
    defer allocator.free(objcopy_res.stderr);
    switch (objcopy_res.term) {
        .exited => |code| if (code != 0) return error.ObjcopyFailed,
        else => return error.ObjcopyFailed,
    }

    const bytes = try tmp.dir.readFileAlloc(tio, "broadcast.bin", allocator, .limited(1024));
    try std.testing.expect(std.mem.indexOfScalar(u8, bytes, 0x62) == null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, &[_]u8{ 0xc4, 0xe2, 0x7d, 0x78, 0xc9 }) != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, &[_]u8{ 0xc4, 0xe2, 0x7d, 0x78, 0xd2 }) != null);
}

test "emits PTR_SCAN_U8_PAIR masked SSE2 tail and 2-instruction hit index with no EVEX prefix" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(allocator);
    defer aw.deinit();
    const src =
        \\@main() -> i32:
        \\L_ENTRY:
        \\    p = add 0, 0
        \\    n = add 0, 8
        \\    a = add 0, 34
        \\    b = add 0, 92
        \\    out = add 0, 0
        \\    EXPAND PTR_SCAN_U8_PAIR out, p, a, b, n
        \\    return out
        \\
    ;
    try emitSource(allocator, src, &aw.writer);
    const out = aw.writer.buffered();

    // SEG-83: the 8..15-byte tail now uses one masked SSE2 compare, and the
    // hit index is folded into `subq %r8,%rdi; addq %rdi,%rax`.
    try std.testing.expect(std.mem.indexOf(u8, out, "cmpq $8, %rcx") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "shll %cl, %edx") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "subq %r8, %rdi") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "addq %rdi, %rax") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "movq %rdi, %rdx") == null);
    try std.testing.expect(std.mem.indexOf(u8, out, "main_scanpair_0_scalar_tail:") != null);

    var asm_text: std.array_list.Managed(u8) = .init(allocator);
    try asm_text.appendSlice("    .text\n");
    var in_scan = false;
    var lines = std.mem.splitScalar(u8, out, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (!in_scan and std.mem.indexOf(u8, line, "vmovd %r9d, %xmm1") != null) in_scan = true;
        if (!in_scan) continue;
        if (std.mem.indexOf(u8, line, "_end:") != null) break;
        if (line.len == 0 or line[0] == '.' or std.mem.indexOfScalar(u8, line, ':') != null) continue;
        try asm_text.appendSlice(line);
        try asm_text.append('\n');
    }

    const tio = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    {
        var f = try tmp.dir.createFile(tio, "seg83_tail.s", .{ .truncate = true });
        defer f.close(tio);
        try f.writeStreamingAll(tio, asm_text.items);
    }
    const as_res = try std.process.run(allocator, tio, .{
        .argv = &.{ "as", "--64", "-o", "seg83_tail.o", "seg83_tail.s" },
        .cwd = .{ .dir = tmp.dir },
    });
    defer allocator.free(as_res.stdout);
    defer allocator.free(as_res.stderr);
    switch (as_res.term) {
        .exited => |code| if (code != 0) return error.AssembleFailed,
        else => return error.AssembleFailed,
    }
    const objcopy_res = try std.process.run(allocator, tio, .{
        .argv = &.{ "objcopy", "-O", "binary", "--only-section=.text", "seg83_tail.o", "seg83_tail.bin" },
        .cwd = .{ .dir = tmp.dir },
    });
    defer allocator.free(objcopy_res.stdout);
    defer allocator.free(objcopy_res.stderr);
    switch (objcopy_res.term) {
        .exited => |code| if (code != 0) return error.ObjcopyFailed,
        else => return error.ObjcopyFailed,
    }
    const bytes = try tmp.dir.readFileAlloc(tio, "seg83_tail.bin", allocator, .limited(4096));
    // No EVEX prefix and no literal 0x62 opcode byte anywhere in the loop.
    try std.testing.expect(std.mem.indexOfScalar(u8, bytes, 0x62) == null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, &[_]u8{ 0xc4, 0xe2, 0x7d, 0x78, 0xc9 }) != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, &[_]u8{ 0x66, 0x0f, 0x74, 0xc1 }) != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, &[_]u8{ 0x66, 0x0f, 0xd7, 0xc0 }) != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, &[_]u8{ 0xd3, 0xe2 }) != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, &[_]u8{ 0x4c, 0x29, 0xc7 }) != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, &[_]u8{ 0x48, 0x01, 0xf8 }) != null);
}
