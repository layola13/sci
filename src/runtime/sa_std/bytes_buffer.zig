const std = @import("std");
const sa_std = @import("../sa_std.zig");
const SA_STD_ERR_INVALID_HANDLE = @import("../sa_std.zig").SA_STD_ERR_INVALID_HANDLE;
const SA_STD_ERR_NO_MEMORY = @import("../sa_std.zig").SA_STD_ERR_NO_MEMORY;
const SA_STD_OK = @import("../sa_std.zig").SA_STD_OK;
const constBytes = @import("../sa_std.zig").constBytes;
const finish = @import("../sa_std.zig").finish;
const finishErr = @import("../sa_std.zig").finishErr;
const getResourceLocked = @import("../sa_std.zig").getResourceLocked;
const registerResource = @import("../sa_std.zig").registerResource;
const sa_std_close = @import("../sa_std.zig").sa_std_close;

/// Growable byte buffer owned by the runtime, registered as a
/// Resource handle like the fmt/env read-back buffers
/// (sa_std/bytes_buffer.sai is the SA-facing ABI).
///
/// psa GAP-net N-7: psa_std modules stage dyn-str bytes into
/// fixed stack arrays (URL/body 4096 B, header name/value
/// 1024 B) because the ptr+len externs need a contiguous
/// pointer and no sanctioned growable surface existed. This
/// buffer is that surface: append without a cap, then read
/// the contiguous data pointer back. The data pointer is
/// borrowed — it stays valid until the next mutating call on
/// the same buffer (append / append_byte / clear / free),
/// the same convention as sa_http_websocket_read_v2's out_ptr.
pub const BytesBufferHandle = struct {
    allocator: std.mem.Allocator,
    bytes: std.array_list.Managed(u8),

    pub fn destroy(self: *BytesBufferHandle) void {
        self.bytes.deinit();
        self.allocator.destroy(self);
    }
};

fn lockRegistry() void {
    while (!sa_std.registry_mutex.tryLock()) {
        std.Thread.yield() catch {};
    }
}

pub export fn sa_bytes_buffer_new() u64 {
    const allocator = std.heap.page_allocator;
    const handle = allocator.create(BytesBufferHandle) catch return 0;
    handle.* = .{
        .allocator = allocator,
        .bytes = std.array_list.Managed(u8).init(allocator),
    };
    return registerResource(.{ .bytes_buffer = handle }) catch {
        handle.destroy();
        return 0;
    };
}

pub export fn sa_bytes_buffer_append(buffer: u64, data_ptr: ?[*]const u8, data_len: u64) i32 {
    const data = constBytes(data_ptr, data_len) catch |err| return finishErr(err);
    lockRegistry();
    defer sa_std.registry_mutex.unlock();
    const resource = getResourceLocked(buffer) orelse return finish(SA_STD_ERR_INVALID_HANDLE);
    switch (resource.*) {
        .bytes_buffer => |buf| {
            buf.bytes.appendSlice(data) catch return finish(SA_STD_ERR_NO_MEMORY);
        },
        else => return finish(SA_STD_ERR_INVALID_HANDLE),
    }
    return finish(SA_STD_OK);
}

pub export fn sa_bytes_buffer_append_byte(buffer: u64, byte: u8) i32 {
    lockRegistry();
    defer sa_std.registry_mutex.unlock();
    const resource = getResourceLocked(buffer) orelse return finish(SA_STD_ERR_INVALID_HANDLE);
    switch (resource.*) {
        .bytes_buffer => |buf| {
            buf.bytes.append(byte) catch return finish(SA_STD_ERR_NO_MEMORY);
        },
        else => return finish(SA_STD_ERR_INVALID_HANDLE),
    }
    return finish(SA_STD_OK);
}

pub export fn sa_bytes_buffer_data(buffer: u64) ?[*]u8 {
    lockRegistry();
    defer sa_std.registry_mutex.unlock();
    const resource = getResourceLocked(buffer) orelse return null;
    return switch (resource.*) {
        .bytes_buffer => |buf| if (buf.bytes.items.len == 0) null else buf.bytes.items.ptr,
        else => null,
    };
}

pub export fn sa_bytes_buffer_len(buffer: u64) u64 {
    lockRegistry();
    defer sa_std.registry_mutex.unlock();
    const resource = getResourceLocked(buffer) orelse return 0;
    return switch (resource.*) {
        .bytes_buffer => |buf| @as(u64, @intCast(buf.bytes.items.len)),
        else => 0,
    };
}

pub export fn sa_bytes_buffer_clear(buffer: u64) i32 {
    lockRegistry();
    defer sa_std.registry_mutex.unlock();
    const resource = getResourceLocked(buffer) orelse return finish(SA_STD_ERR_INVALID_HANDLE);
    switch (resource.*) {
        .bytes_buffer => |buf| buf.bytes.clearRetainingCapacity(),
        else => return finish(SA_STD_ERR_INVALID_HANDLE),
    }
    return finish(SA_STD_OK);
}

pub export fn sa_bytes_buffer_free(buffer: u64) i32 {
    return sa_std_close(buffer);
}

test "sa_bytes_buffer: append, data/len, growth past 4096, clear, bad handle" {
    const testing = std.testing;
    const h = sa_bytes_buffer_new();
    try testing.expect(h != 0);
    defer _ = sa_bytes_buffer_free(h);
    try testing.expectEqual(@as(u64, 0), sa_bytes_buffer_len(h));
    try testing.expect(sa_bytes_buffer_data(h) == null);
    try testing.expectEqual(SA_STD_OK, sa_bytes_buffer_append(h, "hello".ptr, 5));
    try testing.expectEqual(SA_STD_OK, sa_bytes_buffer_append_byte(h, '!'));
    try testing.expectEqual(@as(u64, 6), sa_bytes_buffer_len(h));
    const p = sa_bytes_buffer_data(h) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("hello!", p[0..6]);
    // Grow far past the 4096 B staging cap this surface replaces.
    const chunk: [4096]u8 = @splat('x');
    try testing.expectEqual(SA_STD_OK, sa_bytes_buffer_append(h, &chunk, chunk.len));
    try testing.expectEqual(SA_STD_OK, sa_bytes_buffer_append(h, &chunk, chunk.len));
    try testing.expectEqual(@as(u64, 6 + 8192), sa_bytes_buffer_len(h));
    const p2 = sa_bytes_buffer_data(h) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("hello!", p2[0..6]);
    try testing.expectEqual(@as(u8, 'x'), p2[6 + 8191]);
    try testing.expectEqual(SA_STD_OK, sa_bytes_buffer_clear(h));
    try testing.expectEqual(@as(u64, 0), sa_bytes_buffer_len(h));
    // Bad / wrong-kind handles fail loudly, never silently.
    try testing.expectEqual(@as(u64, 0), sa_bytes_buffer_len(0));
    try testing.expect(sa_bytes_buffer_data(0) == null);
    try testing.expect(sa_bytes_buffer_append(0, "x".ptr, 1) != SA_STD_OK);
    try testing.expect(sa_bytes_buffer_append_byte(0, 'x') != SA_STD_OK);
    try testing.expect(sa_bytes_buffer_clear(0) != SA_STD_OK);
}
