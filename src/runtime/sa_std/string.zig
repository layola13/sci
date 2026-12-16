const std = @import("std");
const constBytes = @import("../sa_std.zig").constBytes;
const lenAsUsize = @import("../sa_std.zig").lenAsUsize;
const openOwnedBufferAlloc = @import("../sa_std.zig").openOwnedBufferAlloc;
const string_allocator = @import("../sa_std.zig").string_allocator;
const stringConcat = @import("../sa_std.zig").stringConcat;
const tilePad = @import("../sa_std.zig").tilePad;

pub export fn sa_string_concat(left_ptr: ?[*]const u8, left_len: u64, right_ptr: ?[*]const u8, right_len: u64) u64 {
    const left = constBytes(left_ptr, left_len) catch return 0;
    const right = constBytes(right_ptr, right_len) catch return 0;
    const owned = stringConcat(left, right) catch return 0;
    return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
}

pub export fn sa_string_from_char_code(code: i32) u64 {
    const byte: u8 = @truncate(@as(u32, @bitCast(code)));
    const owned = string_allocator.alloc(u8, 1) catch return 0;
    owned[0] = byte;
    return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
}

// Horspool skip-table cache (Muse 52861): building the [256]usize
// table per call cost ~0.92us even on an immediate hit (2KB stack
// splat), dominating dense-hit scans (625k needle Index calls in
// sagrep high). Cache needle tables per thread; needle bytes are
// copied and compared, so a reused pointer carrying different
// content cannot false-hit (identity keying measured ~0 in
// 53398: content compare is below noise in the needle-length
// sweep, so the compare stays). Two MRU slots per kind (53398):
// alternating two needles rebuilt the single-entry table every
// call (~27ns/call); the second slot absorbs the alternation.
// Cache cap is 255, the u8 skip-table limit (53398): needles of
// 65..255 bytes previously paid the local-table path
// (~108ns/call). Longer needles keep the local-table path below.
const SkipCache = struct {
    skip: [256]u8 = undefined,
    len: usize = 0,
    ndl: [255]u8 = undefined,
};

const SkipCaches = struct {
    slots: [2]SkipCache = .{ .{}, .{} },
    mru: usize = 0,
};

threadlocal var index_skip_caches: SkipCaches = .{};
threadlocal var fold_skip_caches: SkipCaches = .{};
threadlocal var last_skip_caches: SkipCaches = .{};

// Hot-path counters (Muse 52999/53006): prove the scan hot path
// takes the fast implementation (Horspool + skip cache / len-1
// scalar-pos) and measure cache hit rate. Threadlocal, one
// increment per call on the counted paths.
// kinds: 0 index_of calls, 1 fast-path (memchr candidate /
// skip-cache hit) calls, 2 skip-cache misses (last_index_of
// table rebuilds), 3 len-1 calls, 4 fold calls,
// 5 last_index_of calls.
threadlocal var index_stats: [6]u64 = .{ 0, 0, 0, 0, 0, 0 };

pub export fn sa_string_index_stat(kind: u64) u64 {
    if (kind >= index_stats.len) return 0;
    return index_stats[@as(usize, @intCast(kind))];
}

/// Relative-offset index (Muse 52999): the gosla emitter's
/// __gosla_str_index_from helper call cost ~0.34us, more than the
/// extern itself, and dense-hit scans pay it twice per hit
/// (needle + newline). This entry carries the helper's full
/// semantics in one extern call: -1 absent, empty needle 0,
/// from > hay_len -1, fold != 0 selects ASCII fold compare.
pub export fn sa_string_index_rel(hay_ptr: ?[*]const u8, hay_len: u64, ndl_ptr: ?[*]const u8, ndl_len: u64, from: u64, fold: bool) i32 {
    if (from > hay_len) return -1;
    const r = if (fold)
        sa_string_index_of_fold(hay_ptr, hay_len, ndl_ptr, ndl_len, from)
    else
        sa_string_index_of(hay_ptr, hay_len, ndl_ptr, ndl_len, from);
    if (r < 0) return -1;
    return r - @as(i32, @intCast(from));
}

/// Last byte at or before an exclusive bound (Muse 53159):
/// gosla walk-back to line start was a per-byte str_byte_at SLA
/// loop (~20ns/byte, 0.80us/hit with the needle 40 columns in).
/// Returns the greatest index < min(from, hay_len) holding
/// `byte`, or -1. Vectorized reverse scalar search.
pub export fn sa_string_last_byte(hay_ptr: ?[*]const u8, hay_len: u64, from: u64, byte: u64) i32 {
    const hay = constBytes(hay_ptr, hay_len) catch return -1;
    const end: usize = @as(usize, @intCast(@min(from, hay_len)));
    const hit = std.mem.lastIndexOfScalar(u8, hay[0..end], @truncate(byte)) orelse return -1;
    return @as(i32, @intCast(hit));
}

/// Relative single-byte index (Muse 54671): newline Index in
/// dense-hit scans paid index_rel -> index_of dispatch
/// (~32ns/hit) for a line-length memchr. Direct scalar search
/// from `from`, relative result, -1 absent, from > hay_len -1.
pub export fn sa_string_index_byte(hay_ptr: ?[*]const u8, hay_len: u64, from: u64, byte: u64) i32 {
    if (from > hay_len) return -1;
    const hay = constBytes(hay_ptr, hay_len) catch return -1;
    const start: usize = @as(usize, @intCast(from));
    const hit = std.mem.indexOfScalarPos(u8, hay, start, @truncate(byte)) orelse return -1;
    return @as(i32, @intCast(hit - start));
}

/// Bounded relative single-byte index (Muse 57358):
/// strings.IndexByte over a slice hay[from..to] without
/// materialising the slice. Relative result, -1 absent,
/// bounds clamp to hay_len.
pub export fn sa_string_index_byte_range(hay_ptr: ?[*]const u8, hay_len: u64, from: u64, to: u64, byte: u64) i32 {
    if (from > hay_len) return -1;
    const hay = constBytes(hay_ptr, hay_len) catch return -1;
    const start: usize = @as(usize, @intCast(from));
    const end: usize = @as(usize, @intCast(@min(to, hay_len)));
    if (end <= start) return -1;
    const hit = std.mem.indexOfScalar(u8, hay[start..end], @truncate(byte)) orelse return -1;
    return @as(i32, @intCast(hit));
}

/// Fused index + NUL scan (Muse 57358): det24 pricing showed
/// sagrep low paying two full traversals (binary NUL precheck
/// + needle scan, each ~one memchr pass) while chunked
/// interleaving did not beat two traversals under load
/// (cache-hot assumption fails at load 13). This entry runs
/// the pair/fold vector scan and tracks NUL bytes in the
/// same windows, returning a packed i64: low 32 bits hold
/// rel+1 (0 = absent, rel relative to from), bit 32 is set
/// when a NUL exists in the scanned region [from, end),
/// where end is match_end on a hit and hay_len on a miss.
/// Empty needle: rel 0, region empty. from > hay_len: 0.
/// Dense-fallback remainders close the NUL region with a
/// memchr over the fallback span (cache-hot, dense only).
pub export fn sa_string_index_rel_nul(hay_ptr: ?[*]const u8, hay_len: u64, ndl_ptr: ?[*]const u8, ndl_len: u64, from: u64, fold: bool) i64 {
    if (from > hay_len) return 0;
    const hay = constBytes(hay_ptr, hay_len) catch return 0;
    const ndl = constBytes(ndl_ptr, ndl_len) catch return 0;
    const start: usize = @as(usize, @intCast(from));
    if (ndl.len == 0) return 1;
    var nul = false;
    const m = if (fold)
        memchrIndexFoldNul(hay, ndl, start, &nul)
    else if (ndl.len == 1)
        if (find2FoldNul(hay, start, ndl[0], ndl[0], &nul)) |hit| @as(i32, @intCast(hit)) else -1
    else
        pairIndexNul(hay, ndl, start, &nul);
    var packed_val: i64 = if (m < 0) 0 else @as(i64, m) - @as(i64, @intCast(start)) + 1;
    if (nul) packed_val += 4294967296;
    return packed_val;
}

fn skipCacheHit(cache: *SkipCache, ndl: []const u8) bool {
    return cache.len == ndl.len and std.mem.eql(u8, cache.ndl[0..ndl.len], ndl);
}

fn skipCacheStore(cache: *SkipCache, ndl: []const u8) void {
    @memcpy(cache.ndl[0..ndl.len], ndl);
    cache.len = ndl.len;
}



fn horspoolIndex(hay: []const u8, ndl: []const u8, start: usize, skip: anytype) i32 {
    var i: usize = start;
    const last = hay.len - ndl.len;
    while (i <= last) {
        if (std.mem.eql(u8, hay[i..][0..ndl.len], ndl)) return @as(i32, @intCast(i));
        i += skip[hay[i + ndl.len - 1]];
    }
    return -1;
}

// Vector ASCII fold (Muse 55870): determination DM 56099 priced
// the scalar fold paths -- dual-memchr candidate location is
// quadratic when one case of the last byte is absent from the
// hay (upper-case corpus: every candidate rescans to end of
// hay for the missing lower-case byte), scalar verify and
// len-1 fold and ToLower materialisation are per-byte loops.
// Single-pass dual-byte vector candidate search + vector fold
// verify + vector case conversion replace them; Horspool
// fallback trigger and semantics unchanged.
const V32 = @Vector(32, u8);

fn foldVec(v: V32) V32 {
    const s: @Vector(32, i8) = @bitCast(v);
    const up = (s > @as(@Vector(32, i8), @splat('A' - 1))) &
        (s < @as(@Vector(32, i8), @splat('Z' + 1)));
    return v + @select(u8, up, @as(V32, @splat(32)), @as(V32, @splat(0)));
}

fn upperVec(v: V32) V32 {
    const s: @Vector(32, i8) = @bitCast(v);
    const low = (s > @as(@Vector(32, i8), @splat('a' - 1))) &
        (s < @as(@Vector(32, i8), @splat('z' + 1)));
    return v - @select(u8, low, @as(V32, @splat(32)), @as(V32, @splat(0)));
}

/// First index >= start holding byte a or b (a == b allowed),
/// single vector pass; scalar tail. Never reads past hay.len.
fn find2Fold(hay: []const u8, start: usize, a: u8, b: u8) ?usize {
    const va: V32 = @splat(a);
    const vb: V32 = @splat(b);
    var i: usize = start;
    while (i + 32 <= hay.len) : (i += 32) {
        const v: V32 = hay[i..][0..32].*;
        const eq = (v == va) | (v == vb);
        if (@reduce(.Or, eq)) {
            const bits: u32 = @bitCast(eq);
            return i + @ctz(bits);
        }
    }
    while (i < hay.len) : (i += 1) {
        if (hay[i] == a or hay[i] == b) return i;
    }
    return null;
}

/// Fold-compare hay[i..][0..ndl.len] against the needle.
/// folded_ndl holds the pre-folded needle padded to 32 bytes
/// (valid when ndl.len <= 32). Vector path needs a full 32B
/// hay window so it never reads past hay.len (mmap tail).
/// find2Fold plus NUL tracking (57358): nul is set when a
/// NUL byte exists in [start, hit] (hit inclusive), or in
/// [start, hay.len) on a miss. Windows before the hit are
/// fully covered; the hit window is masked to hit.
fn find2FoldNul(hay: []const u8, start: usize, a: u8, b: u8, nul: *bool) ?usize {
    const va: V32 = @splat(a);
    const vb: V32 = @splat(b);
    const vz: V32 = @splat(0);
    var i: usize = start;
    while (i + 32 <= hay.len) : (i += 32) {
        const v: V32 = hay[i..][0..32].*;
        const eq = (v == va) | (v == vb);
        if (@reduce(.Or, eq)) {
            const bits: u32 = @bitCast(eq);
            const hit = i + @ctz(bits);
            if (!nul.*) {
                const nbits: u32 = @bitCast(v == vz);
                const k = hit - i;
                const mask: u32 = if (k == 31) 0xffffffff else (@as(u32, 1) << @as(u5, @intCast(k + 1))) - 1;
                if (nbits & mask != 0) nul.* = true;
            }
            return hit;
        }
        if (!nul.* and @reduce(.Or, v == vz)) nul.* = true;
    }
    while (i < hay.len) : (i += 1) {
        if (hay[i] == 0) nul.* = true;
        if (hay[i] == a or hay[i] == b) return i;
    }
    return null;
}

fn foldVerify(hay: []const u8, i: usize, ndl: []const u8, folded_ndl: *const [32]u8) bool {
    if (ndl.len <= 32 and i + 32 <= hay.len) {
        const hv: V32 = hay[i..][0..32].*;
        const nv: V32 = folded_ndl.*;
        const bits: u32 = @bitCast(foldVec(hv) == nv);
        const want: u32 = if (ndl.len == 32)
            0xffffffff
        else
            (@as(u32, 1) << @as(u5, @intCast(ndl.len))) - 1;
        return bits & want == want;
    }
    for (ndl, 0..) |byte, j| {
        if (foldAscii(hay[i + j]) != foldAscii(byte)) return false;
    }
    return true;
}

fn foldedNeedle(ndl: []const u8) [32]u8 {
    var folded: [32]u8 = @splat(0);
    if (ndl.len <= 32) {
        for (ndl, 0..) |byte, j| folded[j] = foldAscii(byte);
    }
    return folded;
}

fn horspoolIndexFold(hay: []const u8, ndl: []const u8, start: usize, skip: anytype) i32 {
    const folded = foldedNeedle(ndl);
    var i: usize = start;
    const last = hay.len - ndl.len;
    while (i <= last) {
        if (foldVerify(hay, i, ndl, &folded)) return @as(i32, @intCast(i));
        i += skip[foldAscii(hay[i + ndl.len - 1])];
    }
    return -1;
}

// Dense-candidate fallback (53794): when the needle's last byte
// is common in the hay (e.g. 'r' in source text), restarting the
// vector search per candidate costs more than Horspool's scalar
// skip. 32 candidates inside the first 1024 bytes from the scan
// start switches the remainder of the call to Horspool with the
// cached skip table. Sparse candidates (the dense-hit grep
// shape: one candidate per 160B line) never trigger it.
fn horspoolFallback(hay: []const u8, ndl: []const u8, start: usize) i32 {
    if (ndl.len <= 255) {
        if (skipCacheLookup(&index_skip_caches, ndl)) |cache| {
            return horspoolIndex(hay, ndl, start, &cache.skip);
        }
        const cache = skipCacheVictim(&index_skip_caches);
        cache.skip = @splat(@as(u8, @intCast(ndl.len)));
        for (ndl[0 .. ndl.len - 1], 0..) |byte, j| {
            cache.skip[byte] = @as(u8, @intCast(ndl.len - 1 - j));
        }
        skipCacheStore(cache, ndl);
        return horspoolIndex(hay, ndl, start, &cache.skip);
    }
    var skip: [256]usize = @splat(ndl.len);
    for (ndl[0 .. ndl.len - 1], 0..) |byte, j| {
        skip[byte] = ndl.len - 1 - j;
    }
    return horspoolIndex(hay, ndl, start, skip);
}

fn horspoolFallbackFold(hay: []const u8, ndl: []const u8, start: usize) i32 {
    if (ndl.len <= 255) {
        if (skipCacheLookup(&fold_skip_caches, ndl)) |cache| {
            return horspoolIndexFold(hay, ndl, start, &cache.skip);
        }
        const cache = skipCacheVictim(&fold_skip_caches);
        cache.skip = @splat(@as(u8, @intCast(ndl.len)));
        for (ndl[0 .. ndl.len - 1], 0..) |byte, j| {
            cache.skip[foldAscii(byte)] = @as(u8, @intCast(ndl.len - 1 - j));
        }
        skipCacheStore(cache, ndl);
        return horspoolIndexFold(hay, ndl, start, &cache.skip);
    }
    var skip: [256]usize = @splat(ndl.len);
    for (ndl[0 .. ndl.len - 1], 0..) |byte, j| {
        skip[foldAscii(byte)] = ndl.len - 1 - j;
    }
    return horspoolIndexFold(hay, ndl, start, skip);
}

// Dense-candidate fallback remainder (Muse 56652): det22
// pricing showed the Horspool scalar fallback dominating
// common-last-byte needles (sci-r 'allocator': scan layer
// stream1 22.2ms -> streamc 80.6ms min, C memmem floor
// whole walk+read+scan 10.1ms; tree +59ms over stream1).
// When the dense-candidate trigger fires, glibc memmem
// (Two-Way + SIMD filters) scans the remainder; sparse
// shapes never trigger (low memmem alone measured 77.6ms
// vs memchr-candidate 26.3ms, so memmem is fallback-only,
// not the primary path). Periodic-adversarial O(n*m) is
// also closed on this path. Windows w07 keeps the
// Horspool fallback (same semantics); fold path keeps
// its vector verify. Non-linux/macos keeps Horspool.
extern "c" fn memmem(haystack: ?*const anyopaque, haystacklen: usize, needle: ?*const anyopaque, needlelen: usize) ?*const anyopaque;

fn denseFallback(hay: []const u8, ndl: []const u8, start: usize) i32 {
    const builtin = @import("builtin");
    if (comptime builtin.os.tag == .linux or builtin.os.tag == .macos) {
        if (start + ndl.len > hay.len) return -1;
        const hit = memmem(hay.ptr + start, hay.len - start, ndl.ptr, ndl.len) orelse return -1;
        return @as(i32, @intCast(@intFromPtr(hit) - @intFromPtr(hay.ptr)));
    }
    return horspoolFallback(hay, ndl, start);
}

// Memchr candidate location (Muse 53794): Horspool's scalar skip
// loop ran ~1.3GB/s on the sagrep high corpus (needle Index loop
// 76ms/100MB, 121ns/hit at 160B stride: ~16 candidate positions
// per hit, each paying a full-needle eql). Vectorised search for
// the needle's last byte (std.mem.indexOfScalarPos) finds the
// candidate positions instead; first-byte check rejects most
// false candidates before the eql. A common last byte degrades
// to per-candidate verification, and the periodic-adversarial
// O(n*m) shape is unchanged from Horspool.
fn memchrIndex(hay: []const u8, ndl: []const u8, start: usize) i32 {
    const last_byte = ndl[ndl.len - 1];
    var search: usize = start + ndl.len - 1;
    var candidates: usize = 0;
    while (std.mem.indexOfScalarPos(u8, hay, search, last_byte)) |hit| {
        const i = hit - (ndl.len - 1);
        candidates += 1;
        if (candidates == 32 and hit - start < 1024) {
            return denseFallback(hay, ndl, i);
        }
        if (hay[i] == ndl[0] and std.mem.eql(u8, hay[i..][0..ndl.len], ndl)) {
            return @as(i32, @intCast(i));
        }
        search = hit + 1;
    }
    return -1;
}

// Vector pair-filter candidate location (Muse 56652):
// det22 trigger-rate simulation over sci/src 'allocator'
// showed 181k memchr last-byte candidates over 11.3k
// scan-loop Index calls (avg 16 restarts/call, each paying
// indexOfScalarPos setup), and the dense-candidate
// fallback firing on only 14% of calls -- same-window
// sci-r was 0.962x with memmem fallback alone. Scanning
// 32B windows for first+last byte at needle offset in one
// vector pass makes candidate rate the product of both
// byte frequencies and removes per-candidate restarts;
// sparse shapes (low 'needle-xyz': last byte absent) stay
// a single vector pass. Dense pair-candidates (periodic
// needles) still divert to denseFallback (memmem/Horspool)
// on the same 32-in-1024B trigger. Tail (<32+off bytes
// left) keeps the memchr candidate loop.
fn pairIndex(hay: []const u8, ndl: []const u8, start: usize) i32 {
    const off = ndl.len - 1;
    const vf: V32 = @splat(ndl[0]);
    const vl: V32 = @splat(ndl[off]);
    var i: usize = start;
    var candidates: usize = 0;
    while (i + 32 + off <= hay.len) : (i += 32) {
        const v0: V32 = hay[i..][0..32].*;
        const v1: V32 = hay[i + off ..][0..32].*;
        var bits: u32 = @bitCast((v0 == vf) & (v1 == vl));
        while (bits != 0) {
            const cand = i + @ctz(bits);
            candidates += 1;
            if (candidates == 32 and cand - start < 1024) {
                return denseFallback(hay, ndl, cand);
            }
            if (std.mem.eql(u8, hay[cand..][0..ndl.len], ndl)) {
                return @as(i32, @intCast(cand));
            }
            bits &= bits - 1;
        }
    }
    return memchrIndex(hay, ndl, i);
}

fn memchrIndexFold(hay: []const u8, ndl: []const u8, start: usize) i32 {
    const last_byte = foldAscii(ndl[ndl.len - 1]);
    const alt_byte: u8 = if (last_byte >= 'a' and last_byte <= 'z') last_byte - ('a' - 'A') else last_byte;
    const folded = foldedNeedle(ndl);
    var search: usize = start + ndl.len - 1;
    var candidates: usize = 0;
    // Single-pass dual-byte vector candidate search (55870):
    // the previous dual-memchr window rescanned to end of hay
    // per candidate when one case was absent (quadratic on
    // upper-case corpora, DM 56099).
    while (find2Fold(hay, search, last_byte, alt_byte)) |hit| {
        const i = hit - (ndl.len - 1);
        candidates += 1;
        if (candidates == 32 and hit - start < 1024) {
            return horspoolFallbackFold(hay, ndl, i);
        }
        if (foldAscii(hay[i]) == foldAscii(ndl[0]) and
            foldVerify(hay, i, ndl, &folded))
        {
            return @as(i32, @intCast(i));
        }
        search = hit + 1;
    }
    return -1;
}

fn nulIn(hay: []const u8, lo: usize, hi: usize) bool {
    if (hi <= lo) return false;
    return std.mem.indexOfScalar(u8, hay[lo..hi], 0) != null;
}

// pairIndex plus NUL tracking (57358): the v0 window compare
// gains a NUL compare in the same pass; nul covers
// [start, match_end) on a hit, [start, hay.len) on a miss.
// The dense-fallback span closes with one memchr (dense
// shapes only; sparse low never triggers it).
fn pairIndexNul(hay: []const u8, ndl: []const u8, start: usize, nul: *bool) i32 {
    const off = ndl.len - 1;
    const vf: V32 = @splat(ndl[0]);
    const vl: V32 = @splat(ndl[off]);
    const vz: V32 = @splat(0);
    var i: usize = start;
    var candidates: usize = 0;
    while (i + 32 + off <= hay.len) : (i += 32) {
        const v0: V32 = hay[i..][0..32].*;
        const v1: V32 = hay[i + off ..][0..32].*;
        var bits: u32 = @bitCast((v0 == vf) & (v1 == vl));
        const nbits: u32 = if (nul.*) 0 else @bitCast(v0 == vz);
        while (bits != 0) {
            const cand = i + @ctz(bits);
            candidates += 1;
            if (candidates == 32 and cand - start < 1024) {
                const m = denseFallback(hay, ndl, cand);
                if (!nul.*) {
                    const end = if (m < 0) hay.len else @as(usize, @intCast(m)) + ndl.len;
                    if (nulIn(hay, start, end)) nul.* = true;
                }
                return m;
            }
            if (std.mem.eql(u8, hay[cand..][0..ndl.len], ndl)) {
                if (!nul.*) {
                    const k = cand + ndl.len - i;
                    const mask: u32 = if (k >= 32) 0xffffffff else (@as(u32, 1) << @as(u5, @intCast(k))) - 1;
                    if (nbits & mask != 0 or nulIn(hay, i + 32, cand + ndl.len)) nul.* = true;
                }
                return @as(i32, @intCast(cand));
            }
            bits &= bits - 1;
        }
        if (nbits != 0) nul.* = true;
    }
    return memchrIndexNul(hay, ndl, i, nul);
}

fn memchrIndexNul(hay: []const u8, ndl: []const u8, start: usize, nul: *bool) i32 {
    const last_byte = ndl[ndl.len - 1];
    var search: usize = start + ndl.len - 1;
    var candidates: usize = 0;
    while (std.mem.indexOfScalarPos(u8, hay, search, last_byte)) |hit| {
        const cand = hit - (ndl.len - 1);
        candidates += 1;
        if (candidates == 32 and hit - start < 1024) {
            const m = denseFallback(hay, ndl, cand);
            if (!nul.*) {
                const end = if (m < 0) hay.len else @as(usize, @intCast(m)) + ndl.len;
                if (nulIn(hay, start, end)) nul.* = true;
            }
            return m;
        }
        if (hay[cand] == ndl[0] and std.mem.eql(u8, hay[cand..][0..ndl.len], ndl)) {
            if (!nul.* and nulIn(hay, start, cand + ndl.len)) nul.* = true;
            return @as(i32, @intCast(cand));
        }
        search = hit + 1;
    }
    if (!nul.* and nulIn(hay, start, hay.len)) nul.* = true;
    return -1;
}

// memchrIndexFold plus NUL tracking (57358): find2FoldNul
// covers [search, hit] per candidate and successive searches
// are contiguous, so with the [start, start+off) prefix the
// union is exactly [start, match_end) / [start, hay.len).
// The Horspool fallback span closes with one memchr.
fn memchrIndexFoldNul(hay: []const u8, ndl: []const u8, start: usize, nul: *bool) i32 {
    if (ndl.len == 1) {
        const want = foldAscii(ndl[0]);
        const alt: u8 = if (want >= 'a' and want <= 'z') want - ('a' - 'A') else want;
        if (find2FoldNul(hay, start, want, alt, nul)) |hit| {
            return @as(i32, @intCast(hit));
        }
        return -1;
    }
    const off = ndl.len - 1;
    if (start + off >= hay.len) {
        if (!nul.* and nulIn(hay, start, hay.len)) nul.* = true;
        return -1;
    }
    if (!nul.* and nulIn(hay, start, start + off)) nul.* = true;
    const last_byte = foldAscii(ndl[off]);
    const alt_byte: u8 = if (last_byte >= 'a' and last_byte <= 'z') last_byte - ('a' - 'A') else last_byte;
    const folded = foldedNeedle(ndl);
    var search: usize = start + off;
    var candidates: usize = 0;
    while (find2FoldNul(hay, search, last_byte, alt_byte, nul)) |hit| {
        const cand = hit - off;
        candidates += 1;
        if (candidates == 32 and hit - start < 1024) {
            const m = horspoolFallbackFold(hay, ndl, cand);
            if (!nul.*) {
                const end = if (m < 0) hay.len else @as(usize, @intCast(m)) + ndl.len;
                if (nulIn(hay, hit + 1, end)) nul.* = true;
            }
            return m;
        }
        if (foldAscii(hay[cand]) == foldAscii(ndl[0]) and
            foldVerify(hay, cand, ndl, &folded))
        {
            return @as(i32, @intCast(cand));
        }
        search = hit + 1;
    }
    return -1;
}

fn horspoolLastIndex(hay: []const u8, ndl: []const u8, start: usize, skip: anytype) i32 {
    var i: usize = @min(start, hay.len - ndl.len);
    while (true) {
        if (std.mem.eql(u8, hay[i..][0..ndl.len], ndl)) return @as(i32, @intCast(i));
        const step: usize = skip[hay[i]];
        if (step > i) return -1;
        i -= step;
    }
}

inline fn skipCacheLookup(caches: *SkipCaches, ndl: []const u8) ?*SkipCache {
    if (skipCacheHit(&caches.slots[caches.mru], ndl)) {
        return &caches.slots[caches.mru];
    }
    const other = 1 - caches.mru;
    if (skipCacheHit(&caches.slots[other], ndl)) {
        caches.mru = other;
        return &caches.slots[other];
    }
    return null;
}

inline fn skipCacheVictim(caches: *SkipCaches) *SkipCache {
    // First needle lands in slot 0 (mru start), matching the
    // single-entry layout for the common one-needle workload.
    if (caches.slots[caches.mru].len == 0) {
        return &caches.slots[caches.mru];
    }
    const other = 1 - caches.mru;
    caches.mru = other;
    return &caches.slots[other];
}

pub export fn sa_string_index_of(hay_ptr: ?[*]const u8, hay_len: u64, ndl_ptr: ?[*]const u8, ndl_len: u64, from: u64) i32 {
    index_stats[0] += 1;
    const hay = constBytes(hay_ptr, hay_len) catch return -1;
    const ndl = constBytes(ndl_ptr, ndl_len) catch return -1;
    const start: usize = @as(usize, @intCast(@min(from, hay_len)));
    if (ndl.len == 0) return @as(i32, @intCast(@min(start, hay.len)));
    if (ndl.len > hay.len or start > hay.len - ndl.len) return -1;
    if (ndl.len == 1) {
        index_stats[3] += 1;
        const hit = std.mem.indexOfScalarPos(u8, hay, start, ndl[0]) orelse return -1;
        return @as(i32, @intCast(hit));
    }
    // Pair-filter candidate location (56652, see pairIndex).
    index_stats[1] += 1;
    return pairIndex(hay, ndl, start);
}


fn foldAscii(byte: u8) u8 {
    return if (byte >= 'A' and byte <= 'Z') byte + ('a' - 'A') else byte;
}

/// ASCII case-insensitive index_of (sagrep -i de-copy, 52059): like
/// sa_string_index_of but Horspool skip table and compare fold ASCII
/// case on both sides, so no lowered haystack copy is materialised.
/// Non-ASCII bytes compare exactly.
pub export fn sa_string_index_of_fold(hay_ptr: ?[*]const u8, hay_len: u64, ndl_ptr: ?[*]const u8, ndl_len: u64, from: u64) i32 {
    index_stats[4] += 1;
    const hay = constBytes(hay_ptr, hay_len) catch return -1;
    const ndl = constBytes(ndl_ptr, ndl_len) catch return -1;
    const start: usize = @as(usize, @intCast(@min(from, hay_len)));
    if (ndl.len == 0) return @as(i32, @intCast(@min(start, hay.len)));
    if (ndl.len > hay.len or start > hay.len - ndl.len) return -1;
    if (ndl.len == 1) {
        const want = foldAscii(ndl[0]);
        const alt: u8 = if (want >= 'a' and want <= 'z') want - ('a' - 'A') else want;
        if (find2Fold(hay, start, want, alt)) |hit| {
            return @as(i32, @intCast(hit));
        }
        return -1;
    }
    // Memchr last-byte candidate location, both cases (53794).
    index_stats[1] += 1;
    return memchrIndexFold(hay, ndl, start);
}

pub export fn sa_string_last_index_of(hay_ptr: ?[*]const u8, hay_len: u64, ndl_ptr: ?[*]const u8, ndl_len: u64, from: u64) i32 {
    index_stats[5] += 1;
    const hay = constBytes(hay_ptr, hay_len) catch return -1;
    const ndl = constBytes(ndl_ptr, ndl_len) catch return -1;
    const start: usize = @as(usize, @intCast(@min(from, hay_len)));
    if (ndl.len == 0) return @as(i32, @intCast(@min(start, hay.len)));
    if (ndl.len > hay.len) return -1;
    if (ndl.len == 1) {
        var i: usize = @min(start, hay.len - 1);
        while (true) {
            if (hay[i] == ndl[0]) return @as(i32, @intCast(i));
            if (i == 0) return -1;
            i -= 1;
        }
    }
    // Reverse Boyer-Moore-Horspool: skip table keyed on the hay byte
    // aligned with the needle's first byte.
    if (ndl.len <= 255) {
        if (skipCacheLookup(&last_skip_caches, ndl)) |cache| {
            index_stats[1] += 1;
            return horspoolLastIndex(hay, ndl, start, &cache.skip);
        }
        index_stats[2] += 1;
        const cache = skipCacheVictim(&last_skip_caches);
        cache.skip = @splat(@as(u8, @intCast(ndl.len)));
        var j: usize = ndl.len - 1;
        while (j > 0) : (j -= 1) {
            cache.skip[ndl[j]] = @as(u8, @intCast(j));
        }
        skipCacheStore(cache, ndl);
        return horspoolLastIndex(hay, ndl, start, &cache.skip);
    }
    var skip: [256]usize = @splat(ndl.len);
    var j: usize = ndl.len - 1;
    while (j > 0) : (j -= 1) {
        skip[ndl[j]] = j;
    }
    return horspoolLastIndex(hay, ndl, start, skip);
}

pub export fn sa_string_starts_with(hay_ptr: ?[*]const u8, hay_len: u64, ndl_ptr: ?[*]const u8, ndl_len: u64) i32 {
    const hay = constBytes(hay_ptr, hay_len) catch return 0;
    const ndl = constBytes(ndl_ptr, ndl_len) catch return 0;
    if (ndl.len > hay.len) return 0;
    return if (std.mem.eql(u8, hay[0..ndl.len], ndl)) 1 else 0;
}

pub export fn sa_string_ends_with(hay_ptr: ?[*]const u8, hay_len: u64, ndl_ptr: ?[*]const u8, ndl_len: u64) i32 {
    const hay = constBytes(hay_ptr, hay_len) catch return 0;
    const ndl = constBytes(ndl_ptr, ndl_len) catch return 0;
    if (ndl.len > hay.len) return 0;
    return if (std.mem.eql(u8, hay[hay.len - ndl.len ..], ndl)) 1 else 0;
}

pub export fn sa_string_to_lower_ascii(ptr: ?[*]const u8, len: u64) u64 {
    const bytes = constBytes(ptr, len) catch return 0;
    const owned = string_allocator.alloc(u8, bytes.len) catch return 0;
    var i: usize = 0;
    while (i + 32 <= bytes.len) : (i += 32) {
        const v: V32 = bytes[i..][0..32].*;
        owned[i..][0..32].* = foldVec(v);
    }
    while (i < bytes.len) : (i += 1) {
        const byte = bytes[i];
        owned[i] = if (byte >= 'A' and byte <= 'Z') byte + ('a' - 'A') else byte;
    }
    return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
}

pub export fn sa_string_to_upper_ascii(ptr: ?[*]const u8, len: u64) u64 {
    const bytes = constBytes(ptr, len) catch return 0;
    const owned = string_allocator.alloc(u8, bytes.len) catch return 0;
    var i: usize = 0;
    while (i + 32 <= bytes.len) : (i += 32) {
        const v: V32 = bytes[i..][0..32].*;
        owned[i..][0..32].* = upperVec(v);
    }
    while (i < bytes.len) : (i += 1) {
        const byte = bytes[i];
        owned[i] = if (byte >= 'a' and byte <= 'z') byte - ('a' - 'A') else byte;
    }
    return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
}

pub export fn sa_string_repeat(ptr: ?[*]const u8, len: u64, count: u64) u64 {
    const bytes = constBytes(ptr, len) catch return 0;
    const n = lenAsUsize(count) catch return 0;
    if (n == 0 or bytes.len == 0) {
        const owned = string_allocator.alloc(u8, 0) catch return 0;
        return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
    }
    if (bytes.len > std.math.maxInt(usize) / n) return 0;
    const owned = string_allocator.alloc(u8, bytes.len * n) catch return 0;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        std.mem.copyForwards(u8, owned[i * bytes.len ..][0..bytes.len], bytes);
    }
    return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
}

pub export fn sa_string_pad_start(ptr: ?[*]const u8, len: u64, target_len: u64, pad_ptr: ?[*]const u8, pad_len: u64) u64 {
    const bytes = constBytes(ptr, len) catch return 0;
    const pad = constBytes(pad_ptr, pad_len) catch return 0;
    const target = lenAsUsize(target_len) catch return 0;
    if (target <= bytes.len or pad.len == 0) {
        const owned = string_allocator.dupe(u8, bytes) catch return 0;
        return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
    }
    const owned = string_allocator.alloc(u8, target) catch return 0;
    const fill = target - bytes.len;
    tilePad(owned[0..fill], pad);
    std.mem.copyForwards(u8, owned[fill..][0..bytes.len], bytes);
    return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
}

pub export fn sa_string_pad_end(ptr: ?[*]const u8, len: u64, target_len: u64, pad_ptr: ?[*]const u8, pad_len: u64) u64 {
    const bytes = constBytes(ptr, len) catch return 0;
    const pad = constBytes(pad_ptr, pad_len) catch return 0;
    const target = lenAsUsize(target_len) catch return 0;
    if (target <= bytes.len or pad.len == 0) {
        const owned = string_allocator.dupe(u8, bytes) catch return 0;
        return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
    }
    const owned = string_allocator.alloc(u8, target) catch return 0;
    std.mem.copyForwards(u8, owned[0..bytes.len], bytes);
    tilePad(owned[bytes.len..], pad);
    return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
}

pub export fn sa_string_replace(hay_ptr: ?[*]const u8, hay_len: u64, ndl_ptr: ?[*]const u8, ndl_len: u64, rep_ptr: ?[*]const u8, rep_len: u64, all: u64) u64 {
    const hay = constBytes(hay_ptr, hay_len) catch return 0;
    const ndl = constBytes(ndl_ptr, ndl_len) catch return 0;
    const rep = constBytes(rep_ptr, rep_len) catch return 0;
    const replace_all = all != 0;
    if (ndl.len == 0) {
        if (!replace_all) {
            const owned = string_allocator.alloc(u8, rep.len + hay.len) catch return 0;
            std.mem.copyForwards(u8, owned[0..rep.len], rep);
            std.mem.copyForwards(u8, owned[rep.len..][0..hay.len], hay);
            return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
        }
        // "abc" -> "XaXbXcX": hay.len + 1 slots (checked arithmetic).
        const slots = std.math.add(usize, hay.len, 1) catch return 0;
        const extra = std.math.mul(usize, rep.len, slots) catch return 0;
        const total_empty = std.math.add(usize, hay.len, extra) catch return 0;
        const owned = string_allocator.alloc(u8, total_empty) catch return 0;
        var o: usize = 0;
        for (hay) |byte| {
            std.mem.copyForwards(u8, owned[o..][0..rep.len], rep);
            o += rep.len;
            owned[o] = byte;
            o += 1;
        }
        std.mem.copyForwards(u8, owned[o..][0..rep.len], rep);
        o += rep.len;
        return openOwnedBufferAlloc(string_allocator, owned[0..o]) catch return 0;
    }
    if (ndl.len > hay.len) {
        const owned = string_allocator.dupe(u8, hay) catch return 0;
        return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
    }
    // Locate match starts (first only, or all non-overlapping).
    var starts_i: usize = 0;
    var count: usize = 0;
    var i: usize = 0;
    while (i + ndl.len <= hay.len) {
        if (std.mem.eql(u8, hay[i..][0..ndl.len], ndl)) {
            count += 1;
            if (!replace_all) {
                starts_i = i;
                break;
            }
            i += ndl.len;
            continue;
        }
        i += 1;
    }
    if (count == 0) {
        const owned = string_allocator.dupe(u8, hay) catch return 0;
        return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
    }
    if (!replace_all) {
        const total = std.math.add(usize, hay.len - ndl.len, rep.len) catch return 0;
        const owned = string_allocator.alloc(u8, total) catch return 0;
        std.mem.copyForwards(u8, owned[0..starts_i], hay[0..starts_i]);
        std.mem.copyForwards(u8, owned[starts_i..][0..rep.len], rep);
        std.mem.copyForwards(u8, owned[starts_i + rep.len ..], hay[starts_i + ndl.len ..]);
        return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
    }
    // Second pass emits with all matches swapped (checked arithmetic).
    var total: usize = hay.len;
    i = 0;
    while (i + ndl.len <= hay.len) {
        if (std.mem.eql(u8, hay[i..][0..ndl.len], ndl)) {
            total = std.math.add(usize, total - ndl.len, rep.len) catch return 0;
            i += ndl.len;
        } else {
            i += 1;
        }
    }
    const owned = string_allocator.alloc(u8, total) catch return 0;
    var s: usize = 0;
    var o: usize = 0;
    i = 0;
    while (i + ndl.len <= hay.len) {
        if (std.mem.eql(u8, hay[i..][0..ndl.len], ndl)) {
            std.mem.copyForwards(u8, owned[o..][0..(i - s)], hay[s..i]);
            o += i - s;
            std.mem.copyForwards(u8, owned[o..][0..rep.len], rep);
            o += rep.len;
            i += ndl.len;
            s = i;
        } else {
            i += 1;
        }
    }
    std.mem.copyForwards(u8, owned[o..][0..(hay.len - s)], hay[s..]);
    o += hay.len - s;
    return openOwnedBufferAlloc(string_allocator, owned[0..o]) catch return 0;
}

pub export fn sa_string_code_point_at(ptr: ?[*]const u8, len: u64, idx: u64) i32 {
    const bytes = constBytes(ptr, len) catch return -1;
    const i = lenAsUsize(idx) catch return -1;
    if (i >= bytes.len) return -1;
    return @as(i32, bytes[i]);
}

pub export fn sa_string_from_code_point(code: i32) u64 {
    const scalar: u32 = if (code < 0) 0xfffd else @as(u32, @intCast(code));
    const cp: u32 = if (scalar > 0x10ffff or (scalar >= 0xd800 and scalar <= 0xdfff)) 0xfffd else scalar;
    var buf: [4]u8 = undefined;
    const n: usize = if (cp < 0x80) blk: {
        buf[0] = @as(u8, @intCast(cp));
        break :blk 1;
    } else if (cp < 0x800) blk: {
        buf[0] = @as(u8, @intCast(0xc0 | (cp >> 6)));
        buf[1] = @as(u8, @intCast(0x80 | (cp & 0x3f)));
        break :blk 2;
    } else if (cp < 0x10000) blk: {
        buf[0] = @as(u8, @intCast(0xe0 | (cp >> 12)));
        buf[1] = @as(u8, @intCast(0x80 | ((cp >> 6) & 0x3f)));
        buf[2] = @as(u8, @intCast(0x80 | (cp & 0x3f)));
        break :blk 3;
    } else blk: {
        buf[0] = @as(u8, @intCast(0xf0 | (cp >> 18)));
        buf[1] = @as(u8, @intCast(0x80 | ((cp >> 12) & 0x3f)));
        buf[2] = @as(u8, @intCast(0x80 | ((cp >> 6) & 0x3f)));
        buf[3] = @as(u8, @intCast(0x80 | (cp & 0x3f)));
        break :blk 4;
    };
    const owned = string_allocator.dupe(u8, buf[0..n]) catch return 0;
    return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
}

// Copy semantics (Muse 28027, Str batch I3, option A): Go string([]byte)
// copies the bytes into a fresh owned buffer; the returned handle owns
// the copy, so later mutation of the source slice cannot change the
// string. Same dupe + openOwnedBuffer shape as sa_string_from_code_point.
// Empty input (len 0) yields a valid empty owned buffer: constBytes
// returns an empty slice without dereferencing ptr.
pub export fn sa_string_from_bytes(ptr: ?[*]const u8, len: u64) u64 {
    const bytes = constBytes(ptr, len) catch return 0;
    const owned = string_allocator.dupe(u8, bytes) catch return 0;
    return openOwnedBufferAlloc(string_allocator, owned) catch return 0;
}
