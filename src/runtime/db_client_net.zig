//! The runtime's shared network capability, consulted before SQL clients
//! allocate an error handle, resolve a name, open a socket or send credentials.
const std = @import("std");
const sio = @import("sio");
const policy = @import("sa_policy.zig");

pub fn allowsConnect(host: []const u8, port: u16) bool {
    const now: i64 = @intCast(std.Io.Clock.awake.now(sio.io()).toNanoseconds());
    return policy.gate(std.heap.page_allocator, .{ .net = .{ .host = host, .port = port, .direction = .connect } }, now);
}
