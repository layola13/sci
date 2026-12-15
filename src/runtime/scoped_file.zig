//! Scoped file acquisition for host-library file inputs (muse 55532:
//! dl/TLS bound phase). TLS cert/key/CA files are read by OpenSSL,
//! GnuTLS or the pure-Zig bundle loader, none of which can take a
//! dirfd-relative name; the acquisition therefore happens here and
//! the library is handed either the bound object's bytes or, on
//! Linux, `/proc/self/fd/N` naming the already-acquired descriptor.
//! The descriptor is the authority: the proc path resolves to the
//! opened object itself, never to a fresh ambient lookup of the
//! guest-supplied pathname, so a grant-internal symlink cannot
//! redirect the library outside the grant.
//!
//! Routing mirrors the read surface (muse 55272, std_fs
//! openReadFileForPath): allow/audit keep the ambient host grant,
//! allow-list acquires through the bound layer (fs_read_scope
//! openBoundRead: beneath|no_magic|no_symlinks|no_xdev under the
//! pinned grant fd, exact-file grants identity-verified), deny/ask
//! can only have passed the gate on an identity-bound one-time
//! token, so the ambient open is verified against the identity
//! captured before the gate consumed that token. No context denies.
//! Windows bound acquisition (muse 55604) verifies the final
//! path of the opened object against the grant (windows_bound);
//! readBytes reads from that verified handle, while acquire()
//! returning a name for a C file API still hands back the ambient
//! path after verification, so a check-to-use race remains on
//! that arm (no Windows C TLS consumer is in the current
//! closure; the pure-Zig client reads bytes).
//!
//! dl_open is deliberately NOT routed here: native code cannot be
//! confined by a file grant and stays behind
//! allowsUnconfinedHostInterop (see sa_std/dlopen.zig).

const std = @import("std");
const builtin = @import("builtin");
const sio = @import("sio");
const sa_policy = @import("sa_policy.zig");
const bound_scope = @import("sa_std/fs_read_scope.zig");

const is_linux = builtin.os.tag == .linux;

/// Whole-file cap for cert/key/CA material. Generous for CA bundles
/// and chains; a larger file is a loud error, never a truncation.
pub const max_file_bytes: usize = 64 << 20;

pub const ScopedFile = struct {
    /// Name safe to hand to a C file API: `/proc/self/fd/N` for a
    /// bound/verified descriptor on Linux, the ambient path itself
    /// under an allow/audit host grant (or the Windows residual).
    path_z: [:0]u8,
    fd: i32 = -1,
    allocator: std.mem.Allocator,

    pub fn path(self: *const ScopedFile) [:0]const u8 {
        return self.path_z;
    }

    pub fn deinit(self: *ScopedFile) void {
        if (comptime is_linux) {
            if (self.fd >= 0) _ = std.os.linux.close(self.fd);
        }
        self.allocator.free(self.path_z);
        self.* = undefined;
    }
};

fn ambientOpen(path: []const u8) !i32 {
    // Linux only. NONBLOCK so a fifo/device cannot block the open
    // before its type is verified; cleared once it is a regular file.
    const z = try std.heap.page_allocator.dupeSentinel(u8, path, 0);
    defer std.heap.page_allocator.free(z);
    const rc = std.os.linux.open(z.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = true }, 0);
    switch (std.os.linux.errno(rc)) {
        .SUCCESS => return @intCast(rc),
        .NOENT => return error.FileNotFound,
        .NOTDIR => return error.NotDir,
        .ACCES, .PERM => return error.AccessDenied,
        .ISDIR => return error.IsDir,
        else => return error.InputOutput,
    }
}

fn finishFd(allocator: std.mem.Allocator, fd: i32) !ScopedFile {
    // Linux only: verify a regular file on the opened descriptor,
    // then name that descriptor for the C library.
    errdefer _ = std.os.linux.close(fd);
    var st: std.os.linux.Statx = undefined;
    const rc = std.os.linux.statx(fd, "", std.os.linux.AT.EMPTY_PATH, .{ .TYPE = true }, &st);
    if (std.os.linux.errno(rc) != .SUCCESS or !st.mask.TYPE) return error.InputOutput;
    if (!std.os.linux.S.ISREG(st.mode)) return error.NotRegularFile;
    const fl_rc = std.os.linux.fcntl(fd, std.os.linux.F.GETFL, 0);
    if (std.os.linux.errno(fl_rc) == .SUCCESS) {
        var o: std.os.linux.O = @bitCast(@as(u32, @truncate(fl_rc)));
        if (o.NONBLOCK) {
            o.NONBLOCK = false;
            _ = std.os.linux.fcntl(fd, std.os.linux.F.SETFL, @as(u32, @bitCast(o)));
        }
    }
    const proc = try std.fmt.allocPrintSentinel(allocator, "/proc/self/fd/{d}", .{fd}, 0);
    return .{ .path_z = proc, .fd = fd, .allocator = allocator };
}

/// Acquire `path` for reading under the active fs policy. The gate
/// runs exactly once, here; callers must not pre-gate (a one-time
/// token would be consumed twice) and must keep the ScopedFile
/// alive until the library has finished reading.
pub fn acquire(allocator: std.mem.Allocator, path: []const u8) !ScopedFile {
    if (path.len == 0 or std.mem.indexOfScalar(u8, path, 0) != null)
        return error.InvalidArgument;
    if (comptime !is_linux) @import("policy_bootstrap.zig").policyBootstrap();
    const a = std.heap.page_allocator;
    // Identity pre-capture only where a token could authorize the
    // call (deny/ask); allow/audit/allow-list never consult it.
    const peek = sa_policy.active_context;
    const token_path = is_linux and peek != null and peek.?.policy.fs.mode != .allow and peek.?.policy.fs.mode != .audit and peek.?.policy.fs.mode != .allow_list;
    const expected = if (token_path) bound_scope.identityForPath(a, path) catch null else null;
    const ctx = peek orelse return error.PolicyDenied;
    const now_ns: i64 = @intCast(std.Io.Clock.awake.now(sio.io()).toNanoseconds());
    if (!sa_policy.gateInContext(ctx, a, .{ .fs = .{ .path = path, .write = false } }, now_ns))
        return error.PolicyDenied;
    switch (ctx.policy.fs.mode) {
        .allow, .audit => {
            if (comptime !is_linux) {
                return .{
                    .path_z = try allocator.dupeSentinel(u8, path, 0),
                    .allocator = allocator,
                };
            }
            return finishFd(allocator, try ambientOpen(path));
        },
        .allow_list => {
            if (comptime !is_linux) {
                // muse 55604: final-path bound verification
                // before the ambient name is handed out.
                if (comptime builtin.os.tag == .windows) try @import("windows_bound.zig").checkPath(path, false);
                return .{
                    .path_z = try allocator.dupeSentinel(u8, path, 0),
                    .allocator = allocator,
                };
            }
            const obj = try bound_scope.openBoundRead(a, ctx, path, 0);
            return finishFd(allocator, obj.fd);
        },
        else => {
            if (comptime !is_linux) {
                if (comptime builtin.os.tag == .windows) try @import("windows_bound.zig").checkPath(path, false);
                return .{
                    .path_z = try allocator.dupeSentinel(u8, path, 0),
                    .allocator = allocator,
                };
            }
            const want = expected orelse return error.PolicyDenied;
            const obj = try bound_scope.openAmbientVerified(a, path, 0, want, false);
            return finishFd(allocator, obj.fd);
        },
    }
}

/// Acquire and read the whole file (pure-Zig bundle loaders). The
/// bytes come from the acquired descriptor, never a second lookup.
pub fn readBytes(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    var file = try acquire(allocator, path);
    defer file.deinit();
    if (comptime is_linux) {
        var result = std.array_list.Managed(u8).init(allocator);
        errdefer result.deinit();
        var buf: [16384]u8 = undefined;
        while (true) {
            const remaining = max_file_bytes - result.items.len;
            const want = if (remaining == 0) 1 else @min(buf.len, remaining);
            const rc = std.os.linux.pread(file.fd, &buf, want, @intCast(result.items.len));
            if (std.os.linux.errno(rc) == .INTR) continue;
            if (std.os.linux.errno(rc) != .SUCCESS) return error.InputOutput;
            if (rc == 0) break;
            if (rc > remaining) return error.StreamTooLong;
            try result.appendSlice(buf[0..rc]);
        }
        return result.toOwnedSlice();
    }
    const f = try sio.cwd().openFile(file.path(), .{ .mode = .read_only });
    defer f.close();
    if (comptime builtin.os.tag == .windows) {
        // muse 55604: bytes come from the verified handle, never
        // a second unchecked lookup. (acquire already gated and
        // verified; this binds the read itself to the object.)
        try @import("windows_bound.zig").checkHandle(f.inner.handle, file.path(), false);
    }
    return f.readToEndAlloc(allocator, max_file_bytes);
}
