//! Windows bound-object acquisition (muse 55604).
//!
//! Windows has no openat2 equivalent, so the bound layer here is
//! the DESIGN-55204 candidate made concrete: the lexical policy
//! gate runs first (unchanged), then in allow-list/deny/ask modes
//! the acquired object's final path (GetFinalPathNameByHandleW,
//! which resolves every reparse point on the way) must lie inside
//! a grant root's own final path, component-wise. Escape through
//! a grant-internal junction/symlink therefore denies with
//! PolicyDenied (SA_STD_ERR_PERMISSION_DENIED=10) instead of
//! handing out the outside object. Allow/audit keep the ambient
//! host grant exactly as before; no context never reaches here
//! because the gate already denied.
//!
//! Differences from the Linux openat2 layer, registered rather
//! than papered over:
//!   * The check is post-open: the handle exists before it is
//!     verified. For open/read/write entries the verified handle
//!     is the one handed out or consumed, so no second lookup
//!     happens; the handle is closed on denial before any byte
//!     moves. Entries that must re-resolve by name after the
//!     check (rename, remove, symlink creation, read_link, the
//!     ambient copy fallback) keep a check-to-use race an
//!     attacker with write access to the grant tree could win;
//!     Linux closes that with dirfd-relative syscalls, Windows
//!     has no equivalent in this layer.
//!   * A link that resolves back inside the grant is allowed
//!     (final path inside), where Linux no_symlinks rejects it.
//!   * The grant root is re-resolved per call, not pinned at
//!     install: a grant root that is itself a reparse point
//!     grants nothing (mirroring the Linux install-root link
//!     rejection), but a root replaced by a different real
//!     directory at the same location is the grant location.
//!     Ancestor junctions above the grant root are not detected.
//!   * Deny/ask authorization is a path-keyed one-time token on
//!     Windows (no identity resolver is installed), so the bound
//!     check there is exactness: the final path must equal the
//!     requested path absolutized lexically (GetFullPathNameW).
//!     A token for a path through any link, an 8.3 short name or
//!     a substituted drive therefore denies; Linux binds the
//!     token to object identity instead.
//!   * Hard links inside the grant to outside files are
//!     indistinguishable by final path (same inherent boundary
//!     as Linux), as are bind-like volume mount points whose
//!     final path stays under the grant spelling.
//!
//! The pure predicate (finalWithinGrant/finalEquals/needsBound)
//! is platform-independent and probe-tested on Linux; the Win32
//! half only runs on Windows (cross-compiled, runtime unverified
//! on this host).

const std = @import("std");
const builtin = @import("builtin");
const sa_policy = @import("sa_policy.zig");

const is_windows = builtin.os.tag == .windows;

pub const Handle = if (is_windows) std.os.windows.HANDLE else *anyopaque;

/// Bound verification runs exactly where Linux bound acquisition
/// runs: allow-list (grant containment) and deny/ask (only a
/// one-time token can have passed the gate). Allow/audit are the
/// unconfined host grant and stay ambient.
pub fn needsBound(mode: sa_policy.Mode) bool {
    return switch (mode) {
        .allow, .audit => false,
        .allow_list, .deny, .ask => true,
    };
}

fn activeMode() ?sa_policy.Mode {
    const ctx = sa_policy.active_context orelse return null;
    return ctx.policy.fs.mode;
}

/// True when the current fs mode requires bound verification.
/// Callers invoke this only after the lexical gate passed, so a
/// missing context (gate would have denied) reads as inactive.
pub fn boundActive() bool {
    const mode = activeMode() orelse return false;
    return needsBound(mode);
}

fn isSep(c: u8) bool {
    return c == '\\' or c == '/';
}

const FinalView = struct {
    /// Path text after any \\?\ / \\?\UNC\ / \\ prefix.
    rest: []const u8,
    unc: bool,
};

/// Strip the extended-length prefixes GetFinalPathNameByHandleW
/// returns. Device-namespace paths (\\.\...) and relative or
/// drive-relative paths have no grant containment meaning and
/// fail closed (null).
fn finalView(path: []const u8) ?FinalView {
    if (path.len >= 4 and isSep(path[0]) and isSep(path[1]) and path[2] == '?' and isSep(path[3])) {
        const rest = path[4..];
        if (rest.len >= 4 and std.ascii.eqlIgnoreCase(rest[0..3], "UNC") and isSep(rest[3]))
            return .{ .rest = rest[4..], .unc = true };
        return .{ .rest = rest, .unc = false };
    }
    if (path.len >= 2 and isSep(path[0]) and isSep(path[1])) {
        if (path.len >= 3 and path[2] == '.') return null; // \\.\ device namespace
        return .{ .rest = path[2..], .unc = true };
    }
    // Drive-absolute only: "C:\..." (drive-relative "C:file" and
    // plain relative paths are not final paths).
    if (path.len >= 3 and std.ascii.isAlphabetic(path[0]) and path[1] == ':' and isSep(path[2]))
        return .{ .rest = path, .unc = false };
    return null;
}

const Components = struct {
    rest: []const u8,
    pos: usize = 0,

    fn next(self: *Components) ?[]const u8 {
        while (self.pos < self.rest.len and isSep(self.rest[self.pos])) self.pos += 1;
        if (self.pos >= self.rest.len) return null;
        const start = self.pos;
        while (self.pos < self.rest.len and !isSep(self.rest[self.pos])) self.pos += 1;
        return self.rest[start..self.pos];
    }
};

/// A final path component must be a plain name: no "." / ".."
/// (a resolved final path never carries them; their presence
/// means the input was not final), no alternate-data-stream
/// colon, no trailing dot/space (Win32 strips those on lookup,
/// so spelling equality would lie), no NUL.
fn componentSane(comp: []const u8, is_drive: bool) bool {
    if (comp.len == 0) return false;
    if (std.mem.eql(u8, comp, ".") or std.mem.eql(u8, comp, "..")) return false;
    if (comp[comp.len - 1] == '.' or comp[comp.len - 1] == ' ') return false;
    for (comp, 0..) |c, i| {
        if (c == 0) return false;
        if (c == ':' and !(is_drive and i == 1 and comp.len == 2)) return false;
    }
    return true;
}

fn viewSane(view: FinalView) bool {
    var comps = Components{ .rest = view.rest };
    var count: usize = 0;
    while (comps.next()) |comp| {
        const is_drive = !view.unc and count == 0;
        if (is_drive and !(comp.len == 2 and std.ascii.isAlphabetic(comp[0]) and comp[1] == ':'))
            return false;
        if (!componentSane(comp, is_drive)) return false;
        count += 1;
    }
    // UNC needs at least server+share; a drive root alone is sane.
    return if (view.unc) count >= 2 else count >= 1;
}

/// Component-wise containment of one final path in another.
/// ASCII case folds (Win32 namespace); non-ASCII bytes compare
/// exactly, so a grant and target spelled with different Unicode
/// case forms of the same directory can false-deny -- the final
/// paths both come from the filesystem, which returns the stored
/// spelling, so this only bites across case-variant aliases.
pub fn finalWithinGrant(grant_final: []const u8, target_final: []const u8) bool {
    const grant = finalView(grant_final) orelse return false;
    const target = finalView(target_final) orelse return false;
    if (grant.unc != target.unc) return false;
    if (!viewSane(grant) or !viewSane(target)) return false;
    var grant_comps = Components{ .rest = grant.rest };
    var target_comps = Components{ .rest = target.rest };
    while (grant_comps.next()) |g| {
        const t = target_comps.next() orelse return false;
        if (!std.ascii.eqlIgnoreCase(g, t)) return false;
    }
    return true;
}

pub fn finalEquals(a: []const u8, b: []const u8) bool {
    return finalWithinGrant(a, b) and finalWithinGrant(b, a);
}

/// Lexical parent of a guest path (either separator), or "" when
/// the path has no parent component (bare name, drive root, UNC
/// share root). Callers treat "" as the current directory for a
/// bare name; a root path's parent check resolves to itself via
/// the ancestor walk.
pub fn parentPath(path: []const u8) []const u8 {
    var end = path.len;
    while (end > 0 and isSep(path[end - 1])) end -= 1;
    if (end == 0) return "";
    // A drive root is its own parent ("C:\" must not degrade to
    // the drive-relative "C:").
    if (end == 2 and std.ascii.isAlphabetic(path[0]) and path[1] == ':')
        return if (path.len > 2) path[0..3] else path[0..2];
    var i = end;
    while (i > 0) : (i -= 1) {
        if (isSep(path[i - 1])) {
            var parent_end = i - 1;
            while (parent_end > 0 and isSep(path[parent_end - 1])) parent_end -= 1;
            if (parent_end == 0) {
                // "\file" or "\\file": parent is the root itself.
                return path[0..i];
            }
            // Keep a drive root's trailing separator ("C:\" not
            // "C:", which would mean the drive's current dir).
            if (parent_end == 2 and path[1] == ':') return path[0..i];
            return path[0..parent_end];
        }
    }
    // "C:file" has no separator; its parent is the drive cwd.
    if (end >= 2 and std.ascii.isAlphabetic(path[0]) and path[1] == ':') return path[0..2];
    return "";
}

// ---------------------------------------------------------------------
// Win32 half. Every entry point is a no-op success when bound
// verification is inactive (allow/audit), so call sites stay
// unconditional after the lexical gate.
// ---------------------------------------------------------------------

const FILE_READ_ATTRIBUTES: u32 = 0x0000_0080;
const FILE_SHARE_ALL: u32 = 0x0000_0007; // READ | WRITE | DELETE
const OPEN_EXISTING: u32 = 3;
const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x0020_0000;
const FILE_FLAG_BACKUP_SEMANTICS: u32 = 0x0200_0000;
const FILE_ATTRIBUTE_DIRECTORY: u32 = 0x0000_0010;
const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x0000_0400;
const VOLUME_NAME_DOS: u32 = 0x0;

const ByHandleFileInformation = extern struct {
    file_attributes: u32,
    creation_time: [2]u32,
    last_access_time: [2]u32,
    last_write_time: [2]u32,
    volume_serial_number: u32,
    file_size_high: u32,
    file_size_low: u32,
    number_of_links: u32,
    file_index_high: u32,
    file_index_low: u32,
};

extern "kernel32" fn CreateFileW(
    file_name: [*:0]const u16,
    desired_access: u32,
    share_mode: u32,
    security_attributes: ?*anyopaque,
    creation_disposition: u32,
    flags_and_attributes: u32,
    template_file: ?Handle,
) callconv(.winapi) Handle;
extern "kernel32" fn GetFinalPathNameByHandleW(
    file: Handle,
    file_path: [*]u16,
    file_path_len: u32,
    flags: u32,
) callconv(.winapi) u32;
extern "kernel32" fn GetFullPathNameW(
    file_name: [*:0]const u16,
    buffer_len: u32,
    buffer: [*]u16,
    file_part: ?*?[*:0]u16,
) callconv(.winapi) u32;
extern "kernel32" fn GetFileInformationByHandle(
    file: Handle,
    info: *ByHandleFileInformation,
) callconv(.winapi) i32;
extern "kernel32" fn GetLastError() callconv(.winapi) u32;
extern "kernel32" fn CloseHandle(handle: Handle) callconv(.winapi) i32;

fn invalidHandle(handle: Handle) bool {
    return @intFromPtr(handle) == @as(usize, @bitCast(@as(isize, -1)));
}

fn openForCheck(path: []const u8, reparse: bool) !Handle {
    if (comptime !is_windows) return error.PolicyDenied;
    const a = std.heap.page_allocator;
    const path_w = try std.unicode.utf8ToUtf16LeAllocZ(a, path);
    defer a.free(path_w);
    var flags: u32 = FILE_FLAG_BACKUP_SEMANTICS;
    if (reparse) flags |= FILE_FLAG_OPEN_REPARSE_POINT;
    const handle = CreateFileW(path_w.ptr, FILE_READ_ATTRIBUTES, FILE_SHARE_ALL, null, OPEN_EXISTING, flags, null);
    if (invalidHandle(handle)) {
        return switch (GetLastError()) {
            2, 3 => error.FileNotFound, // FILE_NOT_FOUND, PATH_NOT_FOUND
            5 => error.AccessDenied,
            else => error.InputOutput,
        };
    }
    return handle;
}

fn handleAttributes(handle: Handle) !u32 {
    if (comptime !is_windows) return error.PolicyDenied;
    var info: ByHandleFileInformation = undefined;
    if (GetFileInformationByHandle(handle, &info) == 0) return error.InputOutput;
    return info.file_attributes;
}

fn wideToUtf8(wide: []const u16) ![]u8 {
    return std.unicode.utf16LeToUtf8Alloc(std.heap.page_allocator, wide);
}

/// Final (fully reparse-resolved) DOS path of an open handle,
/// UTF-8, extended-length prefix retained for the predicate.
pub fn finalPathAlloc(handle: Handle) ![]u8 {
    if (comptime !is_windows) return error.PolicyDenied;
    const a = std.heap.page_allocator;
    var cap: u32 = 512;
    while (true) {
        const buf = try a.alloc(u16, cap);
        defer a.free(buf);
        const n = GetFinalPathNameByHandleW(handle, buf.ptr, cap, VOLUME_NAME_DOS);
        if (n == 0) return error.InputOutput;
        if (n < cap) return wideToUtf8(buf[0..n]);
        cap = n + 1;
        if (cap > 1 << 20) return error.InputOutput;
    }
}

/// Lexical absolutization (no reparse resolution) for the
/// deny/ask exactness check.
fn fullPathAlloc(path: []const u8) ![]u8 {
    if (comptime !is_windows) return error.PolicyDenied;
    const a = std.heap.page_allocator;
    const path_w = try std.unicode.utf8ToUtf16LeAllocZ(a, path);
    defer a.free(path_w);
    var cap: u32 = 512;
    while (true) {
        const buf = try a.alloc(u16, cap);
        defer a.free(buf);
        const n = GetFullPathNameW(path_w.ptr, cap, buf.ptr, null);
        if (n == 0) return error.InputOutput;
        if (n < cap) return wideToUtf8(buf[0..n]);
        cap = n + 1;
        if (cap > 1 << 20) return error.InputOutput;
    }
}

const GrantFinal = struct { path: []u8, is_dir: bool };

/// A grant root's final path, or null when the root grants
/// nothing: missing, unopenable, or itself a reparse point
/// (mirrors the Linux install-root link rejection; the root is
/// re-resolved per call, see the module header).
fn grantFinal(grant: []const u8) ?GrantFinal {
    if (comptime !is_windows) return null;
    const open_path = if (grant.len == 0) "." else grant;
    const handle = openForCheck(open_path, true) catch return null;
    defer _ = CloseHandle(handle);
    const attrs = handleAttributes(handle) catch return null;
    if (attrs & FILE_ATTRIBUTE_REPARSE_POINT != 0) return null;
    const path = finalPathAlloc(handle) catch return null;
    return .{ .path = path, .is_dir = attrs & FILE_ATTRIBUTE_DIRECTORY != 0 };
}

/// The verdict for one resolved final path. `requested` is the
/// guest path the object was acquired by (or the parent/ancestor
/// actually checked), used only for deny/ask exactness.
fn verifyFinal(target_final: []const u8, requested: []const u8, write: bool) !void {
    const ctx = sa_policy.active_context orelse return error.PolicyDenied;
    switch (ctx.policy.fs.mode) {
        .allow, .audit => return,
        .allow_list => {
            const grants = if (write) ctx.policy.fs.write else ctx.policy.fs.read;
            for (grants) |grant| {
                const gf = grantFinal(grant) orelse continue;
                defer std.heap.page_allocator.free(gf.path);
                // A file grant authorizes that object only; a
                // directory grant authorizes its subtree.
                const ok = if (gf.is_dir)
                    finalWithinGrant(gf.path, target_final)
                else
                    finalEquals(gf.path, target_final);
                if (ok) return;
            }
            return error.PolicyDenied;
        },
        .deny, .ask => {
            const full = fullPathAlloc(requested) catch return error.PolicyDenied;
            defer std.heap.page_allocator.free(full);
            if (!finalEquals(full, target_final)) return error.PolicyDenied;
        },
    }
}

/// Verify an already-open handle (the acquisition entries hand
/// out or consume this same handle; on denial the caller closes
/// it before any byte moves).
pub fn checkHandle(handle: Handle, requested: []const u8, write: bool) !void {
    if (!boundActive()) return;
    if (comptime !is_windows) return error.PolicyDenied;
    const target_final = finalPathAlloc(handle) catch return error.PolicyDenied;
    defer std.heap.page_allocator.free(target_final);
    try verifyFinal(target_final, requested, write);
}

/// Verify the leaf's own location without following it
/// (read_link: the stored target may point anywhere, the link
/// itself must live in the grant).
pub fn checkLeafLocation(path: []const u8, write: bool) !void {
    if (!boundActive()) return;
    if (comptime !is_windows) return error.PolicyDenied;
    const handle = openForCheck(path, true) catch |err| switch (err) {
        error.FileNotFound => return checkParent(path, write),
        else => return error.PolicyDenied,
    };
    defer _ = CloseHandle(handle);
    try checkHandle(handle, path, write);
}

/// Verify an existing object by path, following reparse points.
/// A missing leaf verifies its nearest existing ancestor instead
/// (exists/metadata of a not-yet-created name inside the grant
/// keeps its ambient not-found semantics, while a missing name
/// under a link to outside still denies). A broken link verifies
/// its location: the ambient operation will report not-found and
/// no outside object is touched.
pub fn checkPath(path: []const u8, write: bool) !void {
    if (!boundActive()) return;
    if (comptime !is_windows) return error.PolicyDenied;
    const handle = openForCheck(path, true) catch |err| switch (err) {
        error.FileNotFound => return checkNearestAncestor(path, write),
        else => return error.PolicyDenied,
    };
    const attrs = handleAttributes(handle) catch {
        _ = CloseHandle(handle);
        return error.PolicyDenied;
    };
    if (attrs & FILE_ATTRIBUTE_REPARSE_POINT == 0) {
        defer _ = CloseHandle(handle);
        return checkHandle(handle, path, write);
    }
    _ = CloseHandle(handle);
    const followed = openForCheck(path, false) catch |err| switch (err) {
        // Broken link: location check only (see header comment).
        error.FileNotFound => return checkLeafLocation(path, write),
        else => return error.PolicyDenied,
    };
    defer _ = CloseHandle(followed);
    try checkHandle(followed, path, write);
}

fn checkNearestAncestor(path: []const u8, write: bool) !void {
    var current = parentPath(path);
    while (true) {
        const candidate = if (current.len == 0) "." else current;
        const handle = openForCheck(candidate, true) catch |err| switch (err) {
            error.FileNotFound => {
                if (current.len == 0) return error.PolicyDenied;
                const next = parentPath(current);
                if (std.mem.eql(u8, next, current)) return error.PolicyDenied;
                current = next;
                continue;
            },
            else => return error.PolicyDenied,
        };
        const attrs = handleAttributes(handle) catch {
            _ = CloseHandle(handle);
            return error.PolicyDenied;
        };
        if (attrs & FILE_ATTRIBUTE_REPARSE_POINT == 0) {
            defer _ = CloseHandle(handle);
            return checkHandle(handle, candidate, write);
        }
        _ = CloseHandle(handle);
        const followed = openForCheck(candidate, false) catch return error.PolicyDenied;
        defer _ = CloseHandle(followed);
        return checkHandle(followed, candidate, write);
    }
}

/// Verify the parent directory a leaf operation acts in (remove,
/// rename, symlink/hard-link creation, create_dir): the leaf
/// itself is never followed, mirroring the Linux parent-fd +
/// leaf-name pattern. Removing or renaming a grant root itself
/// denies because its parent is outside the grant, as on Linux.
pub fn checkParent(path: []const u8, write: bool) !void {
    if (!boundActive()) return;
    const parent = parentPath(path);
    return checkPath(if (parent.len == 0) "." else parent, write);
}

/// Pre-check before a create/truncate open, whose truncation
/// would otherwise damage an outside target before the post-open
/// check could deny: an existing leaf (link or not) must resolve
/// inside the grant -- a broken link denies, since creating
/// through it would create the outside target -- and a missing
/// leaf verifies its parent. The caller still post-checks the
/// opened handle.
pub fn checkCreateTarget(path: []const u8) !void {
    if (!boundActive()) return;
    if (comptime !is_windows) return error.PolicyDenied;
    const handle = openForCheck(path, true) catch |err| switch (err) {
        error.FileNotFound => return checkParent(path, true),
        else => return error.PolicyDenied,
    };
    const attrs = handleAttributes(handle) catch {
        _ = CloseHandle(handle);
        return error.PolicyDenied;
    };
    if (attrs & FILE_ATTRIBUTE_REPARSE_POINT == 0) {
        defer _ = CloseHandle(handle);
        return checkHandle(handle, path, true);
    }
    _ = CloseHandle(handle);
    const followed = openForCheck(path, false) catch return error.PolicyDenied;
    defer _ = CloseHandle(followed);
    try checkHandle(followed, path, true);
}

/// Hard-link source: parents on both sides plus a non-reparse
/// leaf, so a grant-internal link cannot mint a hard link to its
/// outside target (Linux linkat does not follow the source leaf).
/// A missing source keeps ambient not-found semantics.
pub fn checkHardLinkSource(path: []const u8) !void {
    if (!boundActive()) return;
    if (comptime !is_windows) return error.PolicyDenied;
    try checkParent(path, true);
    const handle = openForCheck(path, true) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return error.PolicyDenied,
    };
    defer _ = CloseHandle(handle);
    const attrs = handleAttributes(handle) catch return error.PolicyDenied;
    if (attrs & FILE_ATTRIBUTE_REPARSE_POINT != 0) return error.PolicyDenied;
}

/// Recursive delete has no bound form (a name-based tree walker
/// is not a directory capability); Linux refuses it in bound
/// modes and Windows mirrors that refusal.
pub fn checkRecursiveRemove() !void {
    if (boundActive()) return error.PolicyDenied;
}

/// Canonical path of the bound object itself for canonicalize:
/// the verified final path, extended-length prefix stripped for
/// the guest-visible spelling. Null when bound verification is
/// inactive (caller keeps the ambient realpath).
pub fn canonicalizeBound(allocator: std.mem.Allocator, path: []const u8) !?[]u8 {
    if (!boundActive()) return null;
    if (comptime !is_windows) return error.PolicyDenied;
    const handle = openForCheck(path, false) catch |err| switch (err) {
        error.FileNotFound => return error.FileNotFound,
        else => return error.PolicyDenied,
    };
    defer _ = CloseHandle(handle);
    try checkHandle(handle, path, false);
    const final = try finalPathAlloc(handle);
    defer std.heap.page_allocator.free(final);
    const view = finalView(final) orelse return error.PolicyDenied;
    if (view.unc) {
        const out = try allocator.alloc(u8, view.rest.len + 2);
        out[0] = '\\';
        out[1] = '\\';
        @memcpy(out[2..], view.rest);
        return out;
    }
    return try allocator.dupe(u8, view.rest);
}
