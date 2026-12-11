//! Linux project root held by the trusted host. A policy label selects a grant;
//! it is never reopened to service a request. The caller gets bytes, never an FD.
const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const How = extern struct { flags: u64, mode: u64 = 0, resolve: u64 };
const no_xdev: u64 = 1;
const no_magiclinks: u64 = 2;
const no_symlinks: u64 = 4;
const beneath: u64 = 8;
pub const max_bytes = 16 * 1024 * 1024;

fn checked(rc: usize) !usize {
    return switch (linux.errno(rc)) {
        .SUCCESS => rc,
        .NOENT => error.FileNotFound,
        .MFILE, .NFILE => error.FdQuota,
        .NOMEM => error.OutOfMemory,
        else => error.PolicyDenied,
    };
}

fn open(a: std.mem.Allocator, parent: i32, name: []const u8, flags: linux.O, resolve: u64) !i32 {
    const z = try a.dupeSentinel(u8, name, 0);
    defer a.free(z);
    const how = How{ .flags = @as(u32, @bitCast(flags)), .resolve = resolve };
    return @intCast(try checked(linux.syscall4(.openat2, @bitCast(@as(isize, parent)), @intFromPtr(z.ptr), @intFromPtr(&how), @sizeOf(How))));
}

/// Single Linux filename: do not normalize or interpret request paths as grants.
pub fn leaf(name: []const u8) bool {
    return name.len != 0 and name.len <= 255 and !std.mem.eql(u8, name, ".") and
        !std.mem.eql(u8, name, "..") and std.mem.indexOfAny(u8, name, "/\\\x00") == null;
}
pub const Root = struct {
    fd: ?i32 = null,

    // Unsupported OS/kernel, or a missing/ineligible root, carries no authority.
    pub fn bind(a: std.mem.Allocator, path: []const u8) !Root {
        if (comptime builtin.os.tag != .linux) return .{};
        if (!std.fs.path.isAbsolute(path) or std.mem.indexOfScalar(u8, path, 0) != null) return .{};
        const fd = open(a, linux.AT.FDCWD, path, .{ .PATH = true, .DIRECTORY = true, .CLOEXEC = true }, no_magiclinks | no_symlinks) catch |err| switch (err) {
            error.OutOfMemory, error.FdQuota => return err,
            else => return .{},
        };
        return .{ .fd = fd };
    }
    pub fn close(self: *Root) void {
        if (comptime builtin.os.tag == .linux) {
            if (self.fd) |fd| _ = linux.close(fd);
        }
        self.* = .{};
    }

    /// Pinned directory + one ordinary regular file. An O_PATH inspection
    /// precedes obtaining read access, so special files are never opened for I/O.
    /// The second handle is derived from our live object via the host's procfs;
    /// identity is checked again, and no filesystem-name fallback is permitted.
    pub fn read(self: Root, a: std.mem.Allocator, name: []const u8) ![]u8 {
        if (comptime builtin.os.tag != .linux) return error.PolicyDenied;
        const dir = self.fd orelse return error.PolicyDenied;
        if (!leaf(name)) return error.PolicyDenied;
        const object = try open(a, dir, name, .{ .PATH = true, .CLOEXEC = true }, beneath | no_xdev | no_magiclinks | no_symlinks);
        defer _ = linux.close(object);
        const before = try identity(object);
        if (before.size > max_bytes) return error.TooLarge;
        var buffer: [48]u8 = undefined;
        const fdpath = try std.fmt.bufPrintSentinel(&buffer, "/proc/self/fd/{d}", .{object}, 0);
        const reader: i32 = @intCast(try checked(linux.openat(linux.AT.FDCWD, fdpath.ptr, .{ .ACCMODE = .RDONLY, .CLOEXEC = true, .NONBLOCK = true, .NOCTTY = true }, 0)));
        defer _ = linux.close(reader);
        const after = try identity(reader);
        if (before.ino != after.ino or before.mnt_id != after.mnt_id or before.dev_major != after.dev_major or before.dev_minor != after.dev_minor) return error.PolicyDenied;
        var data: std.ArrayList(u8) = .empty;
        errdefer data.deinit(a);
        try data.ensureTotalCapacity(a, @intCast(@min(after.size, max_bytes)));
        var block: [8192]u8 = undefined;
        while (true) {
            const rc = linux.read(reader, &block, @min(block.len, max_bytes - data.items.len + 1));
            if (linux.errno(rc) == .INTR) continue;
            const count = try checked(rc);
            if (count == 0) break;
            if (count > max_bytes - data.items.len) return error.TooLarge;
            try data.appendSlice(a, block[0..count]);
        }
        return data.toOwnedSlice(a);
    }
};

fn identity(fd: i32) !linux.Statx {
    var st: linux.Statx = undefined;
    _ = try checked(linux.statx(fd, "", linux.AT.EMPTY_PATH, .{ .TYPE = true, .INO = true, .MNT_ID = true, .SIZE = true, .NLINK = true }, &st));
    if (!st.mask.TYPE or !st.mask.INO or !st.mask.MNT_ID or !st.mask.SIZE or !st.mask.NLINK or !linux.S.ISREG(st.mode) or st.nlink != 1) return error.PolicyDenied;
    return st;
}
