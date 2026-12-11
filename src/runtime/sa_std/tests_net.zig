const std = @import("std");
const sa_std = @import("../sa_std.zig");
const AFT = @import("../sa_std.zig").AFT;
const IPPROTOT = @import("../sa_std.zig").IPPROTOT;
const PthreadHandle = @import("../sa_std.zig").PthreadHandle;
const SA_REGEX_EXTENDED = @import("../sa_std.zig").SA_REGEX_EXTENDED;
const SA_STD_ERR_ACCESS = @import("../sa_std.zig").SA_STD_ERR_ACCESS;
const SA_STD_ERR_ALREADY_EXISTS = @import("../sa_std.zig").SA_STD_ERR_ALREADY_EXISTS;
const SA_STD_ERR_INVALID_ARGUMENT = @import("../sa_std.zig").SA_STD_ERR_INVALID_ARGUMENT;
const SA_STD_ERR_INVALID_HANDLE = @import("../sa_std.zig").SA_STD_ERR_INVALID_HANDLE;
const SA_STD_ERR_IO = @import("../sa_std.zig").SA_STD_ERR_IO;
const SA_STD_ERR_NET = @import("../sa_std.zig").SA_STD_ERR_NET;
const SA_STD_ERR_NOT_FOUND = @import("../sa_std.zig").SA_STD_ERR_NOT_FOUND;
const SA_STD_ERR_NO_MEMORY = @import("../sa_std.zig").SA_STD_ERR_NO_MEMORY;
const SA_STD_ERR_PERMISSION_DENIED = @import("../sa_std.zig").SA_STD_ERR_PERMISSION_DENIED;
const SA_STD_ERR_TRUNCATED = @import("../sa_std.zig").SA_STD_ERR_TRUNCATED;
const SA_STD_ERR_UNKNOWN = @import("../sa_std.zig").SA_STD_ERR_UNKNOWN;
const SA_STD_ERR_UNSUPPORTED = @import("../sa_std.zig").SA_STD_ERR_UNSUPPORTED;
const SA_STD_NET_POLL_MAX_HANDLES = @import("../sa_std.zig").SA_STD_NET_POLL_MAX_HANDLES;
const SA_STD_NET_POLL_READ = @import("../sa_std.zig").SA_STD_NET_POLL_READ;
const SA_STD_NET_POLL_WRITE = @import("../sa_std.zig").SA_STD_NET_POLL_WRITE;
const SA_STD_OK = @import("../sa_std.zig").SA_STD_OK;
const SOCKT = @import("../sa_std.zig").SOCKT;
const SOLT = @import("../sa_std.zig").SOLT;
const SOT = @import("../sa_std.zig").SOT;
const SaProcessArgv = @import("../sa_std.zig").SaProcessArgv;
const allocPthreadHandle = @import("../sa_std.zig").allocPthreadHandle;
const applySigpipeIgnore = @import("../sa_std.zig").applySigpipeIgnore;
const buildInterfaceAddressesJson = @import("../sa_std.zig").buildInterfaceAddressesJson;
const builtin = @import("../sa_std.zig").builtin;
const ensureSocketHandle = @import("../sa_std.zig").ensureSocketHandle;
const expectTimeoutRoundedUpWithin = @import("../sa_std.zig").expectTimeoutRoundedUpWithin;
const fail = @import("../sa_std.zig").fail;
const freePthreadHandle = @import("../sa_std.zig").freePthreadHandle;
const getSocketOptBool = @import("../sa_std.zig").getSocketOptBool;
const getSocketOptInt = @import("../sa_std.zig").getSocketOptInt;
const getSocketOptTimeval = @import("../sa_std.zig").getSocketOptTimeval;
const hostBytes = @import("../sa_std.zig").hostBytes;
const is_wasm = @import("../sa_std.zig").is_wasm;
const lxClose = @import("../sa_std.zig").lxClose;
const lxFcntl = @import("../sa_std.zig").lxFcntl;
const lxSocket = @import("../sa_std.zig").lxSocket;
const lxUnlink = @import("../sa_std.zig").lxUnlink;
const netErrorCodeName = @import("../sa_std.zig").netErrorCodeName;
const nsFromTimeval = @import("../sa_std.zig").nsFromTimeval;
const parseIp6FreebsdParts = @import("../sa_std.zig").parseIp6FreebsdParts;
const parseIpv6NumericFreebsd = @import("../sa_std.zig").parseIpv6NumericFreebsd;
const recv_msg_flag_pktinfo = @import("../sa_std.zig").recv_msg_flag_pktinfo;
const recv_msg_flag_timestamp = @import("../sa_std.zig").recv_msg_flag_timestamp;
const recv_multi_max_msgs = @import("../sa_std.zig").recv_multi_max_msgs;
const sa_b64dec_simd = @import("../sa_std.zig").sa_b64dec_simd;
const sa_crypto_random_bytes = @import("../sa_std.zig").sa_crypto_random_bytes;
const sa_deno_atob = @import("../sa_std.zig").sa_deno_atob;
const sa_deno_btoa = @import("../sa_std.zig").sa_deno_btoa;
const sa_deno_random_uuid = @import("../sa_std.zig").sa_deno_random_uuid;
const sa_fmt_buffer_data = @import("../sa_std.zig").sa_fmt_buffer_data;
const sa_fmt_buffer_free = @import("../sa_std.zig").sa_fmt_buffer_free;
const sa_fmt_buffer_len = @import("../sa_std.zig").sa_fmt_buffer_len;
const sa_fs_mkdir_p = @import("../sa_std.zig").sa_fs_mkdir_p;
const sa_hexdec_simd = @import("../sa_std.zig").sa_hexdec_simd;
const sa_hmac_sha1_hex = @import("../sa_std.zig").sa_hmac_sha1_hex;
const sa_hmac_sha256_hex = @import("../sa_std.zig").sa_hmac_sha256_hex;
const sa_mfind_u8 = @import("../sa_std.zig").sa_mfind_u8;
const sa_net_addr_family = @import("../sa_std.zig").sa_net_addr_family;
const sa_net_addr_free = @import("../sa_std.zig").sa_net_addr_free;
const sa_net_addr_host_len = @import("../sa_std.zig").sa_net_addr_host_len;
const sa_net_addr_port = @import("../sa_std.zig").sa_net_addr_port;
const sa_net_tcp_stream_peek = @import("../sa_std.zig").sa_net_tcp_stream_peek;
const sa_num_add_checked = @import("../sa_std.zig").sa_num_add_checked;
const sa_num_mul_checked = @import("../sa_std.zig").sa_num_mul_checked;
const sa_num_sub_checked = @import("../sa_std.zig").sa_num_sub_checked;
const sa_policy = @import("../sa_std.zig").sa_policy;
const sa_regex_buffer_data = @import("../sa_std.zig").sa_regex_buffer_data;
const sa_regex_buffer_free = @import("../sa_std.zig").sa_regex_buffer_free;
const sa_regex_buffer_len = @import("../sa_std.zig").sa_regex_buffer_len;
const sa_regex_compile = @import("../sa_std.zig").sa_regex_compile;
const sa_regex_free = @import("../sa_std.zig").sa_regex_free;
const sa_regex_group_len = @import("../sa_std.zig").sa_regex_group_len;
const sa_regex_group_ptr = @import("../sa_std.zig").sa_regex_group_ptr;
const sa_regex_group_start = @import("../sa_std.zig").sa_regex_group_start;
const sa_std_net_tcp_connect_timeout = @import("../sa_std.zig").sa_std_net_tcp_connect_timeout;
const sa_std_net_tcp_connect_timeout_addr = @import("../sa_std.zig").sa_std_net_tcp_connect_timeout_addr;
const sa_std_net_udp_peer_addr = @import("../sa_std.zig").sa_std_net_udp_peer_addr;
const sa_std_close = @import("../sa_std.zig").sa_std_close;
const sa_std_fs_file_write = @import("../sa_std.zig").sa_std_fs_file_write;
const sa_std_fs_open_read = @import("../sa_std.zig").sa_std_fs_open_read;
const sa_std_fs_open_write = @import("../sa_std.zig").sa_std_fs_open_write;
const sa_std_fs_remove = @import("../sa_std.zig").sa_std_fs_remove;
const sa_std_net_addr_reverse_lookup = @import("../sa_std.zig").sa_std_net_addr_reverse_lookup;
const sa_std_net_error_code_from_native_error = @import("../sa_std.zig").sa_std_net_error_code_from_native_error;
const sa_std_net_error_code_from_posix_errno = @import("../sa_std.zig").sa_std_net_error_code_from_posix_errno;
const sa_std_net_error_code_from_status = @import("../sa_std.zig").sa_std_net_error_code_from_status;
const sa_std_net_error_code_from_wsa_error = @import("../sa_std.zig").sa_std_net_error_code_from_wsa_error;
const sa_std_net_error_code_name = @import("../sa_std.zig").sa_std_net_error_code_name;
const sa_std_net_error_platform = @import("../sa_std.zig").sa_std_net_error_platform;
const sa_std_net_hostname = @import("../sa_std.zig").sa_std_net_hostname;
const sa_std_net_poll_wait = @import("../sa_std.zig").sa_std_net_poll_wait;
const sa_std_net_raw_socket = @import("../sa_std.zig").sa_std_net_raw_socket;
const sa_std_net_socket_getsockopt = @import("../sa_std.zig").sa_std_net_socket_getsockopt;
const sa_std_net_socket_getsockopt_int = @import("../sa_std.zig").sa_std_net_socket_getsockopt_int;
const sa_std_net_socket_setsockopt = @import("../sa_std.zig").sa_std_net_socket_setsockopt;
const sa_std_net_socket_setsockopt_int = @import("../sa_std.zig").sa_std_net_socket_setsockopt_int;
const sa_std_net_tcp_accept = @import("../sa_std.zig").sa_std_net_tcp_accept;
const sa_std_net_tcp_accept_addr = @import("../sa_std.zig").sa_std_net_tcp_accept_addr;
const sa_std_net_tcp_connect = @import("../sa_std.zig").sa_std_net_tcp_connect;
const sa_std_net_tcp_listen = @import("../sa_std.zig").sa_std_net_tcp_listen;
const sa_std_net_tcp_listener_set_reuseaddr = @import("../sa_std.zig").sa_std_net_tcp_listener_set_reuseaddr;
const sa_std_net_tcp_listener_set_reuseport = @import("../sa_std.zig").sa_std_net_tcp_listener_set_reuseport;
const sa_std_net_tcp_stream_keepalive = @import("../sa_std.zig").sa_std_net_tcp_stream_keepalive;
const sa_std_net_tcp_stream_read = @import("../sa_std.zig").sa_std_net_tcp_stream_read;
const sa_std_net_tcp_stream_send_file = @import("../sa_std.zig").sa_std_net_tcp_stream_send_file;
const sa_std_net_tcp_stream_set_keepalive = @import("../sa_std.zig").sa_std_net_tcp_stream_set_keepalive;
const sa_std_net_tcp_stream_set_keepalive_params = @import("../sa_std.zig").sa_std_net_tcp_stream_set_keepalive_params;
const sa_std_net_tcp_stream_set_nodelay = @import("../sa_std.zig").sa_std_net_tcp_stream_set_nodelay;
const sa_std_net_tcp_stream_set_nonblocking = @import("../sa_std.zig").sa_std_net_tcp_stream_set_nonblocking;
const sa_std_net_tcp_stream_set_read_timeout = @import("../sa_std.zig").sa_std_net_tcp_stream_set_read_timeout;
const sa_std_net_tcp_stream_set_ttl = @import("../sa_std.zig").sa_std_net_tcp_stream_set_ttl;
const sa_std_net_tcp_stream_set_write_timeout = @import("../sa_std.zig").sa_std_net_tcp_stream_set_write_timeout;
const sa_std_net_tcp_stream_write = @import("../sa_std.zig").sa_std_net_tcp_stream_write;
const sa_std_net_to_socket_addr_first = @import("../sa_std.zig").sa_std_net_to_socket_addr_first;
const sa_std_net_to_socket_addr_list = @import("../sa_std.zig").sa_std_net_to_socket_addr_list;
const sa_std_net_udp_bind = @import("../sa_std.zig").sa_std_net_udp_bind;
const sa_std_net_udp_broadcast = @import("../sa_std.zig").sa_std_net_udp_broadcast;
const sa_std_net_udp_connect_addr = @import("../sa_std.zig").sa_std_net_udp_connect_addr;
const sa_std_net_udp_local_addr = @import("../sa_std.zig").sa_std_net_udp_local_addr;
const sa_std_net_udp_recv_msg = @import("../sa_std.zig").sa_std_net_udp_recv_msg;
const sa_std_net_udp_recv_multi = @import("../sa_std.zig").sa_std_net_udp_recv_multi;
const sa_std_net_udp_send = @import("../sa_std.zig").sa_std_net_udp_send;
const sa_std_net_udp_set_broadcast = @import("../sa_std.zig").sa_std_net_udp_set_broadcast;
const sa_std_net_udp_set_nonblocking = @import("../sa_std.zig").sa_std_net_udp_set_nonblocking;
const sa_std_net_udp_set_read_timeout = @import("../sa_std.zig").sa_std_net_udp_set_read_timeout;
const sa_std_net_udp_set_ttl = @import("../sa_std.zig").sa_std_net_udp_set_ttl;
const sa_std_net_udp_set_write_timeout = @import("../sa_std.zig").sa_std_net_udp_set_write_timeout;
const sa_std_net_unix_accept = @import("../sa_std.zig").sa_std_net_unix_accept;
const sa_std_net_unix_connect = @import("../sa_std.zig").sa_std_net_unix_connect;
const sa_std_net_unix_datagram_pair = @import("../sa_std.zig").sa_std_net_unix_datagram_pair;
const sa_std_net_unix_datagram_peer_cred = @import("../sa_std.zig").sa_std_net_unix_datagram_peer_cred;
const sa_std_net_unix_datagram_unbound = @import("../sa_std.zig").sa_std_net_unix_datagram_unbound;
const sa_std_net_unix_listen = @import("../sa_std.zig").sa_std_net_unix_listen;
const setSocketOptBool = @import("../sa_std.zig").setSocketOptBool;
const setSocketOptInt = @import("../sa_std.zig").setSocketOptInt;
const setSocketOptTimeval = @import("../sa_std.zig").setSocketOptTimeval;
const tcp_nodelay = @import("../sa_std.zig").tcp_nodelay;
const timevalFromNs = @import("../sa_std.zig").timevalFromNs;

test "runtime network host bytes reject embedded nul" {
    const bad = "127.0.0.1\x00.example";
    try std.testing.expectError(error.InvalidArgument, hostBytes(bad.ptr, bad.len));
    try std.testing.expectEqualStrings("127.0.0.1", try hostBytes("127.0.0.1".ptr, "127.0.0.1".len));
}

test "parseIpv6NumericFreebsd handles full, compressed and embedded forms" {
    const t = std.testing;
    try t.expectEqualSlices(u8, &std.mem.zeroes([16]u8), &parseIpv6NumericFreebsd("::").?);
    try t.expectEqualSlices(u8, &[_]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 }, &parseIpv6NumericFreebsd("::1").?);
    try t.expectEqualSlices(u8, &[_]u8{ 0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0, 7, 0, 8 }, &parseIpv6NumericFreebsd("1:2:3:4:5:6:7:8").?);
    try t.expectEqualSlices(u8, &[_]u8{ 0xfe, 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 }, &parseIpv6NumericFreebsd("fe80::1").?);
    try t.expectEqualSlices(u8, &[_]u8{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 192, 168, 0, 1 }, &parseIpv6NumericFreebsd("::ffff:192.168.0.1").?);
    try t.expect(parseIpv6NumericFreebsd("") == null);
    try t.expect(parseIpv6NumericFreebsd("1:2:3") == null);
    try t.expect(parseIpv6NumericFreebsd("1:2:3:4:5:6:7:8:9") == null);
    try t.expect(parseIpv6NumericFreebsd("1::2::3") == null);
    try t.expect(parseIpv6NumericFreebsd("1:2:3:4:5:6:7:8::") == null);
    try t.expect(parseIpv6NumericFreebsd("gggg::1") == null);
}

test "parseIp6FreebsdParts splits numeric scopes" {
    const t = std.testing;
    const p = parseIp6FreebsdParts("fe80::1%3").?;
    try t.expectEqual(@as(u32, 3), p.scope_id);
    try t.expectEqualSlices(u8, &[_]u8{ 0xfe, 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1 }, &p.addr);
    try t.expect(parseIp6FreebsdParts("::1%") == null);
}

test "net interface addresses json: snapshot contains loopback" {
    const bytes = try buildInterfaceAddressesJson(std.testing.allocator);
    defer std.testing.allocator.free(bytes);
    try std.testing.expect(bytes.len >= 2);
    try std.testing.expectEqual(@as(u8, '['), bytes[0]);
    try std.testing.expectEqual(@as(u8, ']'), bytes[bytes.len - 1]);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "\"name\":\"lo\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "\"address\":\"127.0.0.1\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "\"prefix_len\":8") != null);
}

test "socket helper round trip on raw udp socket" {
    const fd = try lxSocket(AFT.INET, SOCKT.DGRAM | SOCKT.CLOEXEC, IPPROTOT.UDP);
    defer lxClose(fd);

    try setSocketOptBool(fd, SOLT.SOCKET, SOT.BROADCAST, true);
    try std.testing.expect(try getSocketOptBool(fd, SOLT.SOCKET, SOT.BROADCAST));
    try setSocketOptBool(fd, SOLT.SOCKET, SOT.BROADCAST, false);
    try std.testing.expect(!(try getSocketOptBool(fd, SOLT.SOCKET, SOT.BROADCAST)));

    try setSocketOptInt(fd, IPPROTOT.IP, std.posix.IP.TTL, 64);
    try std.testing.expectEqual(@as(i32, 64), try getSocketOptInt(fd, IPPROTOT.IP, std.posix.IP.TTL));

    const timeout_ns: u64 = 1_234_567_890;
    try setSocketOptTimeval(fd, SOLT.SOCKET, SOT.RCVTIMEO, timeout_ns);
    try expectTimeoutRoundedUpWithin(timeout_ns, try getSocketOptTimeval(fd, SOLT.SOCKET, SOT.RCVTIMEO));

    const tv = try timevalFromNs(timeout_ns);
    try std.testing.expectEqual(@as(u64, 1_234_567_000), try nsFromTimeval(tv));
}

test "generic sockopt passthrough updates live udp handle" {
    // net-gate A: bind/connect/send entries are policy-gated now; run
    // under an explicit net=allow context (fixture defined with the
    // net-gate probes below) instead of relying on no context.
    var fx = try NetGateFixture.create(.p2);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_bind(host.ptr, host.len, 0, &handle));
    defer _ = sa_std_close(handle);

    // SOL_SOCKET (1) / SO_BROADCAST (6) through the int convenience form.
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_socket_setsockopt_int(handle, 1, 6, 1));
    var value: i32 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_socket_getsockopt_int(handle, 1, 6, &value));
    try std.testing.expectEqual(@as(i32, 1), value);

    // Byte form: SO_TYPE (3) reads back SOCK_DGRAM (2) as raw bytes.
    var raw: [4]u8 = .{ 0, 0, 0, 0 };
    var out_len: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_socket_getsockopt(handle, 1, 3, &raw, raw.len, &out_len));
    try std.testing.expectEqual(@as(u64, 4), out_len);
    try std.testing.expectEqual(@as(i32, 2), std.mem.readInt(i32, &raw, .little));

    // Byte-form write, cross-checked through the dedicated getter.
    var on: [4]u8 = .{ 1, 0, 0, 0 };
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_socket_setsockopt(handle, 1, 6, &on, on.len));
    var dedicated: i32 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_broadcast(handle, &dedicated));
    try std.testing.expectEqual(@as(i32, 1), dedicated);

    // A bad level and a non-socket handle both fail loudly.
    try std.testing.expect(sa_std_net_socket_setsockopt_int(handle, 9999, 6, 1) != SA_STD_OK);
    try std.testing.expect(sa_std_net_socket_setsockopt_int(0, 1, 6, 1) != SA_STD_OK);
}

test "udp recv_msg reports pktinfo and timestamp" {
    // net-gate A: bind/connect/send entries are policy-gated now; run
    // under an explicit net=allow context (fixture defined with the
    // net-gate probes below) instead of relying on no context.
    var fx = try NetGateFixture.create(.p2);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var receiver: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_bind(host.ptr, host.len, 0, &receiver));
    defer _ = sa_std_close(receiver);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_set_read_timeout(receiver, 5_000_000_000));
    var local_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_local_addr(receiver, &local_handle));
    defer _ = sa_std_close(local_handle);
    const port = sa_net_addr_port(local_handle);
    try std.testing.expect(port != 0);

    // IPPROTO_IP (0) / IP_PKTINFO (8) and SOL_SOCKET (1) / SO_TIMESTAMP (29),
    // enabled through the new passthrough itself.
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_socket_setsockopt_int(receiver, 0, 8, 1));
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_socket_setsockopt_int(receiver, 1, 29, 1));

    var sender: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_bind(host.ptr, host.len, 0, &sender));
    defer _ = sa_std_close(sender);
    var sender_local: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_local_addr(sender, &sender_local));
    defer _ = sa_std_close(sender_local);
    const sender_port = sa_net_addr_port(sender_local);

    var dest_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_to_socket_addr_first(host.ptr, host.len, port, &dest_handle));
    defer _ = sa_std_close(dest_handle);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_connect_addr(sender, dest_handle));
    const payload = "hello";
    var written: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_send(sender, payload.ptr, payload.len, &written));
    try std.testing.expectEqual(@as(u64, payload.len), written);

    var buf: [64]u8 = undefined;
    var read: u64 = 0;
    var src_addr: u64 = 0;
    var dest_addr: u64 = 0;
    var ifindex: u32 = 0;
    var ts_ns: u64 = 0;
    var flags: u32 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_recv_msg(receiver, &buf, buf.len, &read, &src_addr, &dest_addr, &ifindex, &ts_ns, &flags));
    defer _ = sa_std_close(src_addr);
    defer _ = sa_std_close(dest_addr);
    try std.testing.expectEqual(@as(u64, payload.len), read);
    try std.testing.expectEqualStrings(payload, buf[0..read]);
    try std.testing.expect((flags & recv_msg_flag_pktinfo) != 0);
    try std.testing.expect((flags & recv_msg_flag_timestamp) != 0);
    try std.testing.expect(ifindex != 0);
    try std.testing.expect(ts_ns != 0);
    try std.testing.expectEqual(sender_port, sa_net_addr_port(src_addr));
    try std.testing.expectEqual(@as(u32, 2), sa_net_addr_family(dest_addr));
    try std.testing.expectEqual(port, sa_net_addr_port(dest_addr));
}

test "udp recv_multi drains queued datagrams" {
    // net-gate A: bind/connect/send entries are policy-gated now; run
    // under an explicit net=allow context (fixture defined with the
    // net-gate probes below) instead of relying on no context.
    var fx = try NetGateFixture.create(.p2);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var receiver: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_bind(host.ptr, host.len, 0, &receiver));
    defer _ = sa_std_close(receiver);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_set_read_timeout(receiver, 5_000_000_000));
    var local_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_local_addr(receiver, &local_handle));
    defer _ = sa_std_close(local_handle);
    const port = sa_net_addr_port(local_handle);

    var sender: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_bind(host.ptr, host.len, 0, &sender));
    defer _ = sa_std_close(sender);
    var sender_local: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_local_addr(sender, &sender_local));
    defer _ = sa_std_close(sender_local);
    const sender_port = sa_net_addr_port(sender_local);
    var dest_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_to_socket_addr_first(host.ptr, host.len, port, &dest_handle));
    defer _ = sa_std_close(dest_handle);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_connect_addr(sender, dest_handle));

    const payloads = [3][]const u8{ "a", "bb", "ccc" };
    for (payloads) |payload| {
        var written: u64 = 0;
        try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_send(sender, payload.ptr, payload.len, &written));
        try std.testing.expectEqual(@as(u64, payload.len), written);
    }

    var buf: [128]u8 = undefined;
    var lens: [8]u64 = undefined;
    var addrs: [8]u64 = undefined;
    var count: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_recv_multi(receiver, &buf, buf.len, 16, 8, &count, &lens, &addrs));
    try std.testing.expectEqual(@as(u64, 3), count);
    try std.testing.expectEqual(@as(u64, 1), lens[0]);
    try std.testing.expectEqual(@as(u64, 2), lens[1]);
    try std.testing.expectEqual(@as(u64, 3), lens[2]);
    try std.testing.expectEqual(@as(u8, 'a'), buf[0]);
    try std.testing.expectEqual(@as(u8, 'b'), buf[16]);
    try std.testing.expectEqual(@as(u8, 'b'), buf[17]);
    try std.testing.expectEqual(@as(u8, 'c'), buf[32]);
    try std.testing.expectEqual(@as(u8, 'c'), buf[34]);
    for (addrs[0..3]) |addr_handle| {
        defer _ = sa_std_close(addr_handle);
        try std.testing.expectEqual(sender_port, sa_net_addr_port(addr_handle));
    }

    // Argument discipline: an over-cap batch and a zero slot fail.
    var count2: u64 = 0;
    var lens2: [8]u64 = undefined;
    try std.testing.expect(sa_std_net_udp_recv_multi(receiver, &buf, buf.len, 16, recv_multi_max_msgs + 1, &count2, &lens2, null) != SA_STD_OK);
    try std.testing.expect(sa_std_net_udp_recv_multi(receiver, &buf, buf.len, 0, 8, &count2, &lens2, null) != SA_STD_OK);
}

test "unix datagram peer cred matches own process" {
    var left: u64 = 0;
    var right: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_unix_datagram_pair(&left, &right));
    defer _ = sa_std_close(left);
    defer _ = sa_std_close(right);
    var pid: i32 = 0;
    var uid: u32 = 0;
    var gid: u32 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_unix_datagram_peer_cred(left, &pid, &uid, &gid));
    try std.testing.expectEqual(std.os.linux.getpid(), pid);
    try std.testing.expectEqual(std.os.linux.getuid(), uid);
    try std.testing.expectEqual(std.os.linux.getgid(), gid);

    // An unconnected datagram socket has no peer: the kernel
    // answers SO_PEERCRED with the zero credential (pid 0), which
    // is the documented no-peer sentinel, not an error.
    var lone: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_unix_datagram_unbound(&lone));
    defer _ = sa_std_close(lone);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_unix_datagram_peer_cred(lone, &pid, &uid, &gid));
    try std.testing.expectEqual(@as(i32, 0), pid);
}

test "exported tcp and udp socket setters update live handles" {
    const host = "127.0.0.1";

    var udp_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_bind(host.ptr, host.len, 0, &udp_handle));
    defer _ = sa_std_close(udp_handle);

    const udp = try ensureSocketHandle(udp_handle);
    try std.testing.expectEqual(@as(@TypeOf(udp.kind), .udp_socket), udp.kind);

    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_set_nonblocking(udp_handle, 1));
    const udp_flags = try lxFcntl(udp.fd, std.posix.F.GETFL, 0);
    try std.testing.expect((udp_flags & (@as(usize, 1) << @bitOffsetOf(std.posix.O, "NONBLOCK"))) != 0);

    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_set_broadcast(udp_handle, 1));
    try std.testing.expect(try getSocketOptBool(udp.fd, SOLT.SOCKET, SOT.BROADCAST));
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_set_ttl(udp_handle, 64));
    try std.testing.expectEqual(@as(i32, 64), try getSocketOptInt(udp.fd, IPPROTOT.IP, std.posix.IP.TTL));
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_set_read_timeout(udp_handle, 250_000_000));
    try expectTimeoutRoundedUpWithin(250_000_000, try getSocketOptTimeval(udp.fd, SOLT.SOCKET, SOT.RCVTIMEO));
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_set_write_timeout(udp_handle, 250_000_000));
    try expectTimeoutRoundedUpWithin(250_000_000, try getSocketOptTimeval(udp.fd, SOLT.SOCKET, SOT.SNDTIMEO));

    var listener_handle: u64 = 0;
    var bound_port: u32 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_listen(host.ptr, host.len, 0, &listener_handle, &bound_port));
    defer _ = sa_std_close(listener_handle);
    try std.testing.expect(bound_port != 0);

    var client_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_connect(host.ptr, host.len, bound_port, &client_handle));
    defer _ = sa_std_close(client_handle);

    var server_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_accept(listener_handle, &server_handle));
    defer _ = sa_std_close(server_handle);

    const server = try ensureSocketHandle(server_handle);
    try std.testing.expectEqual(@as(@TypeOf(server.kind), .tcp_stream), server.kind);

    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_set_nonblocking(server_handle, 1));
    const server_flags = try lxFcntl(server.fd, std.posix.F.GETFL, 0);
    try std.testing.expect((server_flags & (@as(usize, 1) << @bitOffsetOf(std.posix.O, "NONBLOCK"))) != 0);
    var peek_buf: [1]u8 = undefined;
    // Plain count wrappers report errors negated (W1-DEF-NET-
    // WRITE-AFTER-SHUTDOWN): peek's old +ERR_IO expectation was
    // the conflated contract itself.
    try std.testing.expectEqual(-SA_STD_ERR_IO, sa_net_tcp_stream_peek(server_handle, &peek_buf, peek_buf.len));

    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_set_nodelay(server_handle, 1));
    try std.testing.expect(try getSocketOptBool(server.fd, IPPROTOT.TCP, tcp_nodelay));
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_set_keepalive(server_handle, 1));
    var keepalive_enabled: i32 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_keepalive(server_handle, &keepalive_enabled));
    try std.testing.expectEqual(@as(i32, 1), keepalive_enabled);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_set_ttl(server_handle, 64));
    try std.testing.expectEqual(@as(i32, 64), try getSocketOptInt(server.fd, IPPROTOT.IP, std.posix.IP.TTL));
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_set_read_timeout(server_handle, 250_000_000));
    try expectTimeoutRoundedUpWithin(250_000_000, try getSocketOptTimeval(server.fd, SOLT.SOCKET, SOT.RCVTIMEO));
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_set_write_timeout(server_handle, 250_000_000));
    try expectTimeoutRoundedUpWithin(250_000_000, try getSocketOptTimeval(server.fd, SOLT.SOCKET, SOT.SNDTIMEO));
}

test "tcp accept_addr returns peer stream and socket address" {
    const host = "127.0.0.1";
    var listener_handle: u64 = 0;
    var bound_port: u32 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_listen(host.ptr, host.len, 0, &listener_handle, &bound_port));
    defer _ = sa_std_close(listener_handle);
    try std.testing.expect(bound_port != 0);

    var client_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_connect(host.ptr, host.len, bound_port, &client_handle));
    defer _ = sa_std_close(client_handle);

    var server_handle: u64 = 0;
    var peer_addr_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_accept_addr(listener_handle, &server_handle, &peer_addr_handle));
    defer _ = sa_std_close(server_handle);
    defer _ = sa_net_addr_free(peer_addr_handle);

    try std.testing.expectEqual(@as(u32, 2), sa_net_addr_family(peer_addr_handle));
    try std.testing.expect(sa_net_addr_port(peer_addr_handle) != 0);
    try std.testing.expect(sa_net_addr_host_len(peer_addr_handle) != 0);
}

test "unix socket setters treat tcp-only options as successful no-op" {
    const path = "/tmp/sa_std_unix_setter_test.sock";
    lxUnlink(path) catch |err| switch (err) {
        error.FileNotFound => {},
        else => return err,
    };
    defer lxUnlink(path) catch {};

    var listener_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_unix_listen(path.ptr, path.len, &listener_handle));
    defer _ = sa_std_close(listener_handle);

    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_listener_set_reuseaddr(listener_handle, 1));
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_listener_set_reuseport(listener_handle, 1));

    var client_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_unix_connect(path.ptr, path.len, &client_handle));
    defer _ = sa_std_close(client_handle);

    var server_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_unix_accept(listener_handle, &server_handle));
    defer _ = sa_std_close(server_handle);

    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_set_keepalive(server_handle, 1));
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_set_keepalive_params(server_handle, 60, 10, 5));
}

test "network status maps to stable Rust-style error codes" {
    try std.testing.expectEqual(@as(i32, 0), sa_std_net_error_code_from_status(SA_STD_OK));
    try std.testing.expectEqual(@as(i32, 10), sa_std_net_error_code_from_status(SA_STD_ERR_INVALID_ARGUMENT));
    try std.testing.expectEqual(@as(i32, 11), sa_std_net_error_code_from_status(SA_STD_ERR_INVALID_HANDLE));
    try std.testing.expectEqual(@as(i32, 12), sa_std_net_error_code_from_status(SA_STD_ERR_NOT_FOUND));
    try std.testing.expectEqual(@as(i32, 8), sa_std_net_error_code_from_status(SA_STD_ERR_ACCESS));
    try std.testing.expectEqual(@as(i32, 13), sa_std_net_error_code_from_status(SA_STD_ERR_NO_MEMORY));
    try std.testing.expectEqual(@as(i32, 14), sa_std_net_error_code_from_status(SA_STD_ERR_IO));
    try std.testing.expectEqual(@as(i32, 15), sa_std_net_error_code_from_status(SA_STD_ERR_NET));
    try std.testing.expectEqual(@as(i32, 9), sa_std_net_error_code_from_status(SA_STD_ERR_UNSUPPORTED));
    try std.testing.expectEqual(@as(i32, 14), sa_std_net_error_code_from_status(SA_STD_ERR_TRUNCATED));
    try std.testing.expectEqual(@as(i32, 1), sa_std_net_error_code_from_status(SA_STD_ERR_UNKNOWN));
}

test "hostname reports required length and validates buffers" {
    var length: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_hostname(null, 0, &length));
    try std.testing.expect(length > 0);

    var small: [1]u8 = undefined;
    var small_length: u64 = 0;
    try std.testing.expectEqual(SA_STD_ERR_TRUNCATED, sa_std_net_hostname(&small, small.len, &small_length));
    try std.testing.expectEqual(length, small_length);
    try std.testing.expectEqual(SA_STD_ERR_INVALID_ARGUMENT, sa_std_net_hostname(null, 1, &small_length));
    try std.testing.expectEqual(SA_STD_ERR_INVALID_ARGUMENT, sa_std_net_hostname(&small, small.len, null));
}


test "dns forward lookup rejects an unresolvable name" {
    const bad = "nonexistent.invalid";
    var handle: u64 = 77;
    const rc = sa_std_net_to_socket_addr_list(bad.ptr, bad.len, 80, &handle);
    try std.testing.expect(rc != SA_STD_OK);
    try std.testing.expectEqual(@as(u64, 0), handle);
}

test "POSIX errno maps to Rust-style network error kinds" {
    try std.testing.expectEqual(@as(i32, 3), sa_std_net_error_code_from_posix_errno(111));
    try std.testing.expectEqual(@as(i32, 4), sa_std_net_error_code_from_posix_errno(110));
    try std.testing.expectEqual(@as(i32, 6), sa_std_net_error_code_from_posix_errno(11));
    try std.testing.expectEqual(@as(i32, 15), sa_std_net_error_code_from_posix_errno(101));
    try std.testing.expectEqual(@as(i32, 21), sa_std_net_error_code_from_posix_errno(113));
    try std.testing.expectEqual(@as(i32, 16), sa_std_net_error_code_from_posix_errno(98));
    try std.testing.expectEqual(@as(i32, 17), sa_std_net_error_code_from_posix_errno(99));
    try std.testing.expectEqual(@as(i32, 18), sa_std_net_error_code_from_posix_errno(104));
    try std.testing.expectEqual(@as(i32, 19), sa_std_net_error_code_from_posix_errno(103));
    try std.testing.expectEqual(@as(i32, 20), sa_std_net_error_code_from_posix_errno(107));
    try std.testing.expectEqual(@as(i32, 22), sa_std_net_error_code_from_posix_errno(32));
    try std.testing.expectEqual(@as(i32, 24), sa_std_net_error_code_from_posix_errno(4));
    try std.testing.expectEqual(@as(i32, 2), sa_std_net_error_code_from_posix_errno(-2));
    try std.testing.expectEqual(@as(i32, 1), sa_std_net_error_code_from_posix_errno(99999));
}

test "WSA error maps to Rust-style network error kinds" {
    try std.testing.expectEqual(@as(i32, 3), sa_std_net_error_code_from_wsa_error(10061));
    try std.testing.expectEqual(@as(i32, 4), sa_std_net_error_code_from_wsa_error(10060));
    try std.testing.expectEqual(@as(i32, 6), sa_std_net_error_code_from_wsa_error(10035));
    try std.testing.expectEqual(@as(i32, 15), sa_std_net_error_code_from_wsa_error(10051));
    try std.testing.expectEqual(@as(i32, 21), sa_std_net_error_code_from_wsa_error(10065));
    try std.testing.expectEqual(@as(i32, 16), sa_std_net_error_code_from_wsa_error(10048));
    try std.testing.expectEqual(@as(i32, 17), sa_std_net_error_code_from_wsa_error(10049));
    try std.testing.expectEqual(@as(i32, 18), sa_std_net_error_code_from_wsa_error(10054));
    try std.testing.expectEqual(@as(i32, 19), sa_std_net_error_code_from_wsa_error(10053));
    try std.testing.expectEqual(@as(i32, 20), sa_std_net_error_code_from_wsa_error(10057));
    try std.testing.expectEqual(@as(i32, 24), sa_std_net_error_code_from_wsa_error(10004));
    try std.testing.expectEqual(@as(i32, 2), sa_std_net_error_code_from_wsa_error(11001));
    try std.testing.expectEqual(@as(i32, 1), sa_std_net_error_code_from_wsa_error(99999));
}

test "network error code names are stable" {
    var buffer: [32]u8 = undefined;
    var length: u64 = 0;
    try std.testing.expectEqual(@as(i32, 0), sa_std_net_error_code_name(3, &buffer, buffer.len, &length));
    try std.testing.expectEqual(@as(u64, 18), length);
    try std.testing.expectEqualStrings("connection_refused", buffer[0..length]);
    try std.testing.expectEqual(@as(i32, 9), sa_std_net_error_code_name(3, &buffer, 9, &length));
    try std.testing.expectEqual(@as(i32, 0), sa_std_net_error_code_name(999, null, 0, &length));
    try std.testing.expectEqualStrings("unknown", netErrorCodeName(999));
}

test "native network error facade reports POSIX platform" {
    try std.testing.expectEqual(@as(i32, 1), sa_std_net_error_platform());
    try std.testing.expectEqual(@as(i32, 3), sa_std_net_error_code_from_native_error(111));
}


test "tcp stream send_file moves file bytes over loopback" {
    const host = "127.0.0.1";
    const path = "sa_std_sendfile_probe.bin";
    _ = sa_std_fs_remove(path.ptr, path.len);
    var payload_buf: [528]u8 = undefined;
    for (&payload_buf, 0..) |*byte, idx| byte.* = "sendfile-payload-0123456789abcdef"[@mod(idx, 33)];
    const payload: []const u8 = &payload_buf;
    var file_handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_fs_open_write(path.ptr, path.len, 1, &file_handle));
    var written: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_fs_file_write(file_handle, payload.ptr, payload.len, &written));
    try std.testing.expectEqual(@as(u64, payload.len), written);
    try std.testing.expectEqual(SA_STD_OK, sa_std_close(file_handle));
    // sendfile(2) needs a readable input fd: reopen for reading.
    try std.testing.expectEqual(SA_STD_OK, sa_std_fs_open_read(path.ptr, path.len, &file_handle));
    defer {
        _ = sa_std_close(file_handle);
        _ = sa_std_fs_remove(path.ptr, path.len);
    }
    var listener: u64 = 0;
    var bound_port: u32 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_listen(host.ptr, host.len, 0, &listener, &bound_port));
    defer _ = sa_std_close(listener);
    try std.testing.expect(bound_port != 0);
    var client: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_connect(host.ptr, host.len, bound_port, &client));
    defer _ = sa_std_close(client);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_set_read_timeout(client, 5_000_000_000));
    var server_side: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_accept(listener, &server_side));
    defer _ = sa_std_close(server_side);

    // Full send from offset 0.
    var sent: u64 = 0;
    var next_offset: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_send_file(server_side, file_handle, 0, payload.len, &sent, &next_offset));
    try std.testing.expectEqual(@as(u64, payload.len), sent);
    try std.testing.expectEqual(@as(u64, payload.len), next_offset);
    var received: [528]u8 = undefined;
    var total: u64 = 0;
    while (total < payload.len) {
        var got: u64 = 0;
        try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_read(client, received[total..].ptr, payload.len - total, &got));
        try std.testing.expect(got != 0);
        total += got;
    }
    try std.testing.expectEqualSlices(u8, payload, &received);

    // Offset send: the file position is explicit, so a second send
    // from offset 33 moves exactly payload[33..66].
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_send_file(server_side, file_handle, 33, 33, &sent, &next_offset));
    try std.testing.expectEqual(@as(u64, 33), sent);
    try std.testing.expectEqual(@as(u64, 66), next_offset);
    var slice_buf: [33]u8 = undefined;
    total = 0;
    while (total < 33) {
        var got: u64 = 0;
        try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_stream_read(client, slice_buf[total..].ptr, 33 - total, &got));
        try std.testing.expect(got != 0);
        total += got;
    }
    try std.testing.expectEqualSlices(u8, payload[33..66], &slice_buf);

    // Bad handles fail loudly.
    try std.testing.expectEqual(SA_STD_ERR_INVALID_HANDLE, sa_std_net_tcp_stream_send_file(0, file_handle, 0, 1, &sent, &next_offset));
    try std.testing.expectEqual(SA_STD_ERR_INVALID_HANDLE, sa_std_net_tcp_stream_send_file(server_side, 0, 0, 1, &sent, &next_offset));
}

test "TCP connect timeout by resolved address" {
    // net-gate A: bind/connect/send entries are policy-gated now; run
    // under an explicit net=allow context (fixture defined with the
    // net-gate probes below) instead of relying on no context.
    var fx = try NetGateFixture.create(.p2);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var listener: u64 = 0;
    var port: u32 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_listen(host.ptr, host.len, 0, &listener, &port));
    defer _ = sa_std_close(listener);

    var address: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_to_socket_addr_first(host.ptr, host.len, port, &address));
    defer _ = sa_net_addr_free(address);

    var client: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_connect_timeout_addr(address, 500_000_000, &client));
    defer _ = sa_std_close(client);

    var accepted: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_accept(listener, &accepted));
    defer _ = sa_std_close(accepted);

    var untouched: u64 = 99;
    try std.testing.expectEqual(SA_STD_ERR_INVALID_ARGUMENT, sa_std_net_tcp_connect_timeout_addr(address, 0, &untouched));
    try std.testing.expectEqual(@as(u64, 0), untouched);
    try std.testing.expectEqual(SA_STD_ERR_INVALID_HANDLE, sa_std_net_tcp_connect_timeout_addr(0, 500_000_000, &untouched));
    try std.testing.expectEqual(@as(u64, 0), untouched);
}

test "TCP connect timeout rejects zero duration" {
    var handle: u64 = 99;
    const host = "127.0.0.1";
    try std.testing.expectEqual(SA_STD_ERR_INVALID_ARGUMENT, sa_std_net_tcp_connect_timeout(host.ptr, host.len, 80, 0, &handle));
    try std.testing.expectEqual(@as(u64, 0), handle);
}

test "UDP connect by resolved address" {
    // net-gate A: bind/connect/send entries are policy-gated now; run
    // under an explicit net=allow context (fixture defined with the
    // net-gate probes below) instead of relying on no context.
    var fx = try NetGateFixture.create(.p2);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var server: u64 = 0;
    var client: u64 = 0;
    var server_addr: u64 = 0;
    var target_addr: u64 = 0;
    var peer_addr: u64 = 0;
    var port: u32 = 0;

    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_bind(host.ptr, host.len, 0, &server));
    defer _ = sa_std_close(server);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_local_addr(server, &server_addr));
    defer _ = sa_net_addr_free(server_addr);
    port = sa_net_addr_port(server_addr);
    try std.testing.expect(port != 0);

    try std.testing.expectEqual(SA_STD_OK, sa_std_net_to_socket_addr_first(host.ptr, host.len, port, &target_addr));
    defer _ = sa_net_addr_free(target_addr);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_bind(host.ptr, host.len, 0, &client));
    defer _ = sa_std_close(client);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_connect_addr(client, target_addr));
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_peer_addr(client, &peer_addr));
    defer _ = sa_net_addr_free(peer_addr);
    try std.testing.expectEqual(port, sa_net_addr_port(peer_addr));
    try std.testing.expectEqual(@as(u32, 2), sa_net_addr_family(peer_addr));
    try std.testing.expectEqual(SA_STD_ERR_INVALID_HANDLE, sa_std_net_udp_connect_addr(client, 0));
    try std.testing.expectEqual(SA_STD_ERR_INVALID_HANDLE, sa_std_net_udp_connect_addr(0, target_addr));
}


// ---------------------------------------------------------------------
// host-authority net-gate probes (muse 47641/47657, plan §3 N01-N20).
//
// In-process direct calls to the sa_std_net_* surface (no frontend
// emission), policy injected through the existing PolicyContext
// install path. Every probe asserts the post-fix expectation, so on
// unfixed main the deny probes fail (the pre-fix red table) and turn
// green when the A-segment gates land. Each probe prints its actual
// status before asserting so a red run still yields the full table.
// Targets are loopback + ephemeral ports only. Setup handles are
// acquired under P2 (net=allow); the probed call runs under the
// tier named in the plan. Fixtures save/restore the previously
// active context so neighbouring tests are unaffected.

const NetGateTier = enum { p0, p1, p1b, p1_host, p1_listen, p1_listen_wild, p1_old, p1_pg5432, p2, p3 };

const NetGateFixture = struct {
    ctx: sa_policy.PolicyContext,
    prev: ?*sa_policy.PolicyContext = null,
    installed: bool = false,
    finished: bool = false,

    fn create(tier: NetGateTier) !NetGateFixture {
        const text: []const u8 = switch (tier) {
            .p0 => "{\"permissions\":{\"net\":{\"mode\":\"deny\"}}}",
            .p1 => "{\"permissions\":{\"net\":{\"mode\":\"allow-list\",\"allow\":[\"connect:127.0.0.1:*\"]}}}",
            .p1b => "{\"permissions\":{\"net\":{\"mode\":\"allow-list\",\"allow\":[\"connect:127.0.0.0/8:*\"]}}}",
            .p1_host => "{\"permissions\":{\"net\":{\"mode\":\"allow-list\",\"allow\":[\"connect:localhost:*\"]}}}",
            .p1_listen => "{\"permissions\":{\"net\":{\"mode\":\"allow-list\",\"allow\":[\"listen:127.0.0.1:*\"]}}}",
            .p1_listen_wild => "{\"permissions\":{\"net\":{\"mode\":\"allow-list\",\"allow\":[\"listen:0.0.0.0:*\"]}}}",
            .p1_old => "{\"permissions\":{\"net\":{\"mode\":\"allow-list\",\"allow\":[\"127.0.0.1:*\"]}}}",
            .p1_pg5432 => "{\"permissions\":{\"net\":{\"mode\":\"allow-list\",\"allow\":[\"connect:127.0.0.1:5432\"]}}}",
            .p2 => "{\"permissions\":{\"net\":{\"mode\":\"allow\"}}}",
            .p3 => "{\"permissions\":{\"net\":{\"mode\":\"allow\"},\"fs\":{\"mode\":\"allow\"},\"env\":{\"mode\":\"allow\"},\"run\":{\"mode\":\"allow\"},\"time\":{\"mode\":\"allow\"},\"random\":{\"mode\":\"allow\"}}}",
        };
        const policy = try sa_policy.parsePolicyJson(std.testing.allocator, text);
        var self = NetGateFixture{
            .ctx = sa_policy.PolicyContext.init(std.testing.allocator, 47641, policy),
        };
        self.ctx.trusted_native = tier == .p3;
        return self;
    }

    fn install(self: *NetGateFixture) void {
        self.prev = sa_policy.active_context;
        sa_policy.installContext(&self.ctx);
        self.installed = true;
    }

    fn deinit(self: *NetGateFixture) void {
        if (self.finished) return;
        self.finished = true;
        if (self.installed) {
            if (self.prev) |prev| {
                sa_policy.installContext(prev);
            } else {
                sa_policy.clearContext();
            }
            self.installed = false;
        }
        self.ctx.deinit(std.testing.allocator);
    }
};

fn netGateCheck(id: []const u8, actual: i32, expected: i32) bool {
    std.debug.print("NETGATE {s} actual={d} expected={d}\n", .{ id, actual, expected });
    return actual == expected;
}

fn netGateCheckBool(id: []const u8, label: []const u8, actual: bool) bool {
    std.debug.print("NETGATE {s} {s}={}\n", .{ id, label, actual });
    return actual;
}

fn netGateClose(handle: u64) void {
    if (handle != 0) _ = sa_std_close(handle);
}

const NetGateTcpListener = struct { handle: u64, port: u32 };

fn netGateTcpListener() !NetGateTcpListener {
    const host = "127.0.0.1";
    var handle: u64 = 0;
    var port: u32 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_tcp_listen(host.ptr, host.len, 0, &handle, &port));
    try std.testing.expect(handle != 0);
    try std.testing.expect(port != 0);
    return .{ .handle = handle, .port = port };
}

/// Positive control: accept the queued connection and move one byte.
fn netGateAcceptEcho(listener: u64, client: u64) bool {
    var server: u64 = 0;
    if (sa_std_net_tcp_accept(listener, &server) != SA_STD_OK) return false;
    defer netGateClose(server);
    const payload = "x";
    var written: u64 = 0;
    if (sa_std_net_tcp_stream_write(client, payload.ptr, payload.len, &written) != SA_STD_OK) return false;
    if (written != payload.len) return false;
    var buf: [8]u8 = undefined;
    var read: u64 = 0;
    if (sa_std_net_tcp_stream_read(server, &buf, buf.len, &read) != SA_STD_OK) return false;
    return read == 1 and buf[0] == 'x';
}

const NetGateUdp = struct { handle: u64, port: u32 };

fn netGateUdpBind(host: []const u8) !NetGateUdp {
    var handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_bind(host.ptr, host.len, 0, &handle));
    try std.testing.expect(handle != 0);
    var local: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_local_addr(handle, &local));
    defer netGateClose(local);
    const port = sa_net_addr_port(local);
    try std.testing.expect(port != 0);
    return .{ .handle = handle, .port = port };
}

const NetGateRecv = struct { status: i32, read: u64 };

fn netGateUdpRecv(handle: u64, buf: []u8) NetGateRecv {
    var read: u64 = 0;
    var addr: u64 = 0;
    const status = sa_std.sa_std_net_udp_recv_from(handle, buf.ptr, buf.len, &read, &addr);
    netGateClose(addr);
    return .{ .status = status, .read = read };
}

fn netGateAddrHandle(host: []const u8, port: u32) !u64 {
    var handle: u64 = 0;
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_to_socket_addr_first(host.ptr, host.len, port, &handle));
    try std.testing.expect(handle != 0);
    return handle;
}

test "net-gate N01 connect_timeout denied under P0" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const listener = try netGateTcpListener();
    defer netGateClose(listener.handle);
    setup.deinit();

    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var client: u64 = 0;
    const status = sa_std_net_tcp_connect_timeout(host.ptr, host.len, listener.port, 500_000_000, &client);
    defer netGateClose(client);
    var ok = netGateCheck("N01", status, SA_STD_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N01", "no_handle", client == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N02 connect_timeout allowed under P1" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const listener = try netGateTcpListener();
    defer netGateClose(listener.handle);
    setup.deinit();

    var fx = try NetGateFixture.create(.p1);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var client: u64 = 0;
    const status = sa_std_net_tcp_connect_timeout(host.ptr, host.len, listener.port, 500_000_000, &client);
    defer netGateClose(client);
    var ok = netGateCheck("N02", status, SA_STD_OK);
    ok = netGateCheckBool("N02", "echo", status == SA_STD_OK and netGateAcceptEcho(listener.handle, client)) and ok;
    try std.testing.expect(ok);
}

test "net-gate N03 connect_timeout_all denied under P0" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const listener = try netGateTcpListener();
    defer netGateClose(listener.handle);
    setup.deinit();

    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var client: u64 = 0;
    const status = sa_std.sa_std_net_tcp_connect_timeout_all(host.ptr, host.len, listener.port, 500_000_000, &client);
    defer netGateClose(client);
    var ok = netGateCheck("N03", status, SA_STD_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N03", "no_handle", client == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N04 connect_timeout_addr allowed under P1b CIDR" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const listener = try netGateTcpListener();
    defer netGateClose(listener.handle);
    const addr = try netGateAddrHandle("127.0.0.1", listener.port);
    defer netGateClose(addr);
    setup.deinit();

    var fx = try NetGateFixture.create(.p1b);
    defer fx.deinit();
    fx.install();
    var client: u64 = 0;
    const status = sa_std_net_tcp_connect_timeout_addr(addr, 500_000_000, &client);
    defer netGateClose(client);
    var ok = netGateCheck("N04", status, SA_STD_OK);
    ok = netGateCheckBool("N04", "echo", status == SA_STD_OK and netGateAcceptEcho(listener.handle, client)) and ok;
    try std.testing.expect(ok);
}

test "net-gate N05 connect_timeout_addr denied under P0" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const listener = try netGateTcpListener();
    defer netGateClose(listener.handle);
    const addr = try netGateAddrHandle("127.0.0.1", listener.port);
    defer netGateClose(addr);
    setup.deinit();

    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    var client: u64 = 0;
    const status = sa_std_net_tcp_connect_timeout_addr(addr, 500_000_000, &client);
    defer netGateClose(client);
    var ok = netGateCheck("N05", status, SA_STD_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N05", "no_handle", client == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N06 connect_timeout_addr hostname entry does not match IP" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const listener = try netGateTcpListener();
    defer netGateClose(listener.handle);
    const addr = try netGateAddrHandle("127.0.0.1", listener.port);
    defer netGateClose(addr);
    setup.deinit();

    var fx = try NetGateFixture.create(.p1_host);
    defer fx.deinit();
    fx.install();
    var client: u64 = 0;
    const status = sa_std_net_tcp_connect_timeout_addr(addr, 500_000_000, &client);
    defer netGateClose(client);
    var ok = netGateCheck("N06", status, SA_STD_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N06", "no_handle", client == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N07 tcp_listen denied under P0" {
    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var handle: u64 = 0;
    var port: u32 = 0;
    const status = sa_std_net_tcp_listen(host.ptr, host.len, 0, &handle, &port);
    defer netGateClose(handle);
    var ok = netGateCheck("N07", status, SA_STD_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N07", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N08 tcp_listen allowed under listen entry" {
    var fx = try NetGateFixture.create(.p1_listen);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var handle: u64 = 0;
    var port: u32 = 0;
    const status = sa_std_net_tcp_listen(host.ptr, host.len, 0, &handle, &port);
    defer netGateClose(handle);
    var ok = netGateCheck("N08", status, SA_STD_OK);
    ok = netGateCheckBool("N08", "bound_port_nonzero", port != 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N09 tcp_listen wildcard denied under connect-only P1" {
    var fx = try NetGateFixture.create(.p1);
    defer fx.deinit();
    fx.install();
    const host = "0.0.0.0";
    var handle: u64 = 0;
    var port: u32 = 0;
    const status = sa_std_net_tcp_listen(host.ptr, host.len, 0, &handle, &port);
    defer netGateClose(handle);
    var ok = netGateCheck("N09", status, SA_STD_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N09", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N10 udp_bind denied under P0" {
    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var handle: u64 = 0;
    const status = sa_std_net_udp_bind(host.ptr, host.len, 0, &handle);
    defer netGateClose(handle);
    var ok = netGateCheck("N10", status, SA_STD_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N10", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N11 udp_connect denied under P0" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const receiver = try netGateUdpBind("127.0.0.1");
    defer netGateClose(receiver.handle);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_set_read_timeout(receiver.handle, 300_000_000));
    const sender = try netGateUdpBind("127.0.0.1");
    defer netGateClose(sender.handle);
    setup.deinit();

    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    const status = sa_std.sa_std_net_udp_connect(sender.handle, host.ptr, host.len, receiver.port);
    var ok = netGateCheck("N11", status, SA_STD_ERR_PERMISSION_DENIED);
    // Positive evidence on the unfixed path: if connect went
    // through, a datagram must actually arrive.
    var received = false;
    if (status == SA_STD_OK) {
        const payload = "n11";
        var written: u64 = 0;
        if (sa_std_net_udp_send(sender.handle, payload.ptr, payload.len, &written) == SA_STD_OK) {
            var buf: [16]u8 = undefined;
            const got = netGateUdpRecv(receiver.handle, &buf);
            received = got.status == SA_STD_OK and got.read == payload.len;
        }
    }
    ok = netGateCheckBool("N11", "datagram_received", received) == false and ok;
    try std.testing.expect(ok);
}

test "net-gate N12 udp_send_to non-listed host denied under P1" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const receiver = try netGateUdpBind("127.0.0.2");
    defer netGateClose(receiver.handle);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_set_read_timeout(receiver.handle, 300_000_000));
    const sender = try netGateUdpBind("127.0.0.1");
    defer netGateClose(sender.handle);
    setup.deinit();

    var fx = try NetGateFixture.create(.p1);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.2";
    const payload = "n12";
    var written: u64 = 0;
    const status = sa_std.sa_std_net_udp_send_to(sender.handle, payload.ptr, payload.len, host.ptr, host.len, receiver.port, &written);
    var ok = netGateCheck("N12", status, SA_STD_ERR_PERMISSION_DENIED);
    var buf: [16]u8 = undefined;
    const got = netGateUdpRecv(receiver.handle, &buf);
    std.debug.print("NETGATE N12 recv_status={d} recv_read={d}\n", .{ got.status, got.read });
    ok = netGateCheckBool("N12", "not_received", got.read == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N13 udp_send_to_vectored non-listed host denied under P1" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const receiver = try netGateUdpBind("127.0.0.2");
    defer netGateClose(receiver.handle);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_set_read_timeout(receiver.handle, 300_000_000));
    const sender = try netGateUdpBind("127.0.0.1");
    defer netGateClose(sender.handle);
    setup.deinit();

    var fx = try NetGateFixture.create(.p1);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.2";
    var payload = [_]u8{ 'n', '1', '3' };
    const iovs = [_]sa_std.sa_net_iov{.{ .base = &payload, .len = payload.len }};
    var written: u64 = 0;
    const status = sa_std.sa_std_net_udp_send_to_vectored(sender.handle, &iovs, iovs.len, host.ptr, host.len, receiver.port, &written);
    var ok = netGateCheck("N13", status, SA_STD_ERR_PERMISSION_DENIED);
    var buf: [16]u8 = undefined;
    const got = netGateUdpRecv(receiver.handle, &buf);
    std.debug.print("NETGATE N13 recv_status={d} recv_read={d}\n", .{ got.status, got.read });
    ok = netGateCheckBool("N13", "not_received", got.read == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N14 udp_connect_addr denied under P0" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const receiver = try netGateUdpBind("127.0.0.1");
    defer netGateClose(receiver.handle);
    const sender = try netGateUdpBind("127.0.0.1");
    defer netGateClose(sender.handle);
    const addr = try netGateAddrHandle("127.0.0.1", receiver.port);
    defer netGateClose(addr);
    setup.deinit();

    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    const status = sa_std_net_udp_connect_addr(sender.handle, addr);
    try std.testing.expect(netGateCheck("N14", status, SA_STD_ERR_PERMISSION_DENIED));
}

test "net-gate N15 raw_socket denied under P2 managed allow" {
    var fx = try NetGateFixture.create(.p2);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    // AF_INET / SOCK_DGRAM / IPPROTO_ICMP (ping socket form).
    // OS refusal maps to SA_STD_ERR_ACCESS, policy refusal to
    // SA_STD_ERR_PERMISSION_DENIED; the codes must not conflate.
    const status = sa_std_net_raw_socket(2, 2, 1, &handle);
    defer netGateClose(handle);
    var ok = netGateCheck("N15", status, SA_STD_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N15", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N16 raw_socket not policy-denied under P3 trusted" {
    var fx = try NetGateFixture.create(.p3);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = sa_std_net_raw_socket(2, 2, 1, &handle);
    defer netGateClose(handle);
    std.debug.print("NETGATE N16 actual={d} handle_nonzero={}\n", .{ status, handle != 0 });
    // OK, or an OS-layer refusal (ACCESS/UNSUPPORTED); never a
    // policy PERMISSION_DENIED misjudgement under trusted_native.
    try std.testing.expect(status == SA_STD_OK or status == SA_STD_ERR_ACCESS or status == SA_STD_ERR_UNSUPPORTED);
    if (status == SA_STD_OK) try std.testing.expect(handle != 0);
}

test "net-gate N17 multicast join strong gate" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const socket = try netGateUdpBind("127.0.0.1");
    defer netGateClose(socket.handle);
    setup.deinit();

    const group = "239.255.0.1";
    const iface = "127.0.0.1";
    var ok = true;
    for ([_]NetGateTier{ .p0, .p1, .p2 }) |tier| {
        var fx = try NetGateFixture.create(tier);
        defer fx.deinit();
        fx.install();
        const status = sa_std.sa_std_net_udp_join_multicast_v4(socket.handle, group.ptr, group.len, iface.ptr, iface.len);
        std.debug.print("NETGATE N17 tier={s} ", .{@tagName(tier)});
        ok = netGateCheck("N17", status, SA_STD_ERR_PERMISSION_DENIED) and ok;
        if (status == SA_STD_OK) {
            // Undo a successful unfixed join so later tiers and
            // the P3 leg start from the same state.
            var cleanup = try NetGateFixture.create(.p3);
            defer cleanup.deinit();
            cleanup.install();
            _ = sa_std.sa_std_net_udp_leave_multicast_v4(socket.handle, group.ptr, group.len, iface.ptr, iface.len);
            cleanup.deinit();
        }
        fx.deinit();
    }
    {
        var fx = try NetGateFixture.create(.p3);
        defer fx.deinit();
        fx.install();
        const status = sa_std.sa_std_net_udp_join_multicast_v4(socket.handle, group.ptr, group.len, iface.ptr, iface.len);
        std.debug.print("NETGATE N17 tier=p3 actual={d}\n", .{status});
        ok = (status == SA_STD_OK or status == SA_STD_ERR_ACCESS or status == SA_STD_ERR_UNSUPPORTED or status == SA_STD_ERR_NET or status == SA_STD_ERR_IO) and ok;
        if (status == SA_STD_OK) {
            const leave = sa_std.sa_std_net_udp_leave_multicast_v4(socket.handle, group.ptr, group.len, iface.ptr, iface.len);
            std.debug.print("NETGATE N17 leave_p3 actual={d}\n", .{leave});
            ok = (leave == SA_STD_OK) and ok;
        }
    }
    try std.testing.expect(ok);
}

test "net-gate N18 tcp_connect regression anchor P0 deny P1 allow" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const listener = try netGateTcpListener();
    defer netGateClose(listener.handle);
    setup.deinit();

    const host = "127.0.0.1";
    var ok = true;
    {
        var fx = try NetGateFixture.create(.p0);
        defer fx.deinit();
        fx.install();
        var client: u64 = 0;
        const status = sa_std_net_tcp_connect(host.ptr, host.len, listener.port, &client);
        defer netGateClose(client);
        ok = netGateCheck("N18-p0", status, SA_STD_ERR_PERMISSION_DENIED) and ok;
        ok = netGateCheckBool("N18-p0", "no_handle", client == 0) and ok;
    }
    {
        var fx = try NetGateFixture.create(.p1);
        defer fx.deinit();
        fx.install();
        var client: u64 = 0;
        const status = sa_std_net_tcp_connect(host.ptr, host.len, listener.port, &client);
        defer netGateClose(client);
        ok = netGateCheck("N18-p1", status, SA_STD_OK) and ok;
        ok = netGateCheckBool("N18-p1", "echo", status == SA_STD_OK and netGateAcceptEcho(listener.handle, client)) and ok;
    }
    try std.testing.expect(ok);
}

test "net-gate N19 sa_net wrapper layer denied under P0" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const receiver = try netGateUdpBind("127.0.0.1");
    defer netGateClose(receiver.handle);
    const sender = try netGateUdpBind("127.0.0.1");
    defer netGateClose(sender.handle);
    setup.deinit();

    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var ok = true;
    {
        const result = sa_std.sa_net_tcp_listener_bind(host.ptr, host.len, 0);
        std.debug.print("NETGATE N19 listener_bind status={d} value={d}\n", .{ result.status, result.value });
        ok = (result.status == SA_STD_ERR_PERMISSION_DENIED and result.value == 0) and ok;
        netGateClose(result.value);
    }
    {
        // Wrapper returns the handle cast to i32 on success, the
        // bare status code on failure.
        const result = sa_std.sa_net_udp_bind(host.ptr, host.len, 0);
        std.debug.print("NETGATE N19 udp_bind result={d}\n", .{result});
        ok = (result == SA_STD_ERR_PERMISSION_DENIED) and ok;
        if (result > 0 and result != SA_STD_ERR_PERMISSION_DENIED) netGateClose(@intCast(result));
    }
    {
        // Count wrapper negates error statuses.
        const payload = "n19";
        const result = sa_std.sa_net_udp_send_to(sender.handle, payload.ptr, payload.len, host.ptr, host.len, @intCast(receiver.port));
        std.debug.print("NETGATE N19 udp_send_to result={d}\n", .{result});
        ok = (result == -SA_STD_ERR_PERMISSION_DENIED) and ok;
    }
    try std.testing.expect(ok);
}

test "net-gate N20 connect_timeout DNS oracle denied before resolution" {
    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    // Unresolvable name: a gate-before-DNS implementation answers
    // PERMISSION_DENIED; resolving first leaks a DNS error code.
    const host = "net-gate-nonexistent.invalid";
    var client: u64 = 0;
    const status = sa_std_net_tcp_connect_timeout(host.ptr, host.len, 443, 500_000_000, &client);
    defer netGateClose(client);
    var ok = netGateCheck("N20", status, SA_STD_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N20", "no_handle", client == 0) and ok;
    try std.testing.expect(ok);
}

// ---------------------------------------------------------------------
// net-gate B segment: direction isolation + legacy-key invalidation.
// p1 = connect:127.0.0.1:* only; p1_listen = listen:127.0.0.1:* only;
// p1_old = legacy unprefixed 127.0.0.1:* (strictly invalid).

test "net-gate N21 connect grant does not allow tcp_listen" {
    var fx = try NetGateFixture.create(.p1);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var handle: u64 = 0;
    var port: u32 = 0;
    const status = sa_std_net_tcp_listen(host.ptr, host.len, 0, &handle, &port);
    defer netGateClose(handle);
    var ok = netGateCheck("N21", status, SA_STD_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N21", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N22 listen grant does not allow connect" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const listener = try netGateTcpListener();
    defer netGateClose(listener.handle);
    setup.deinit();

    var fx = try NetGateFixture.create(.p1_listen);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var client: u64 = 0;
    const status = sa_std_net_tcp_connect_timeout(host.ptr, host.len, listener.port, 500_000_000, &client);
    defer netGateClose(client);
    var ok = netGateCheck("N22", status, SA_STD_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N22", "no_handle", client == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N23 listen wildcard needs wildcard listen entry" {
    {
        var fx = try NetGateFixture.create(.p1_listen);
        defer fx.deinit();
        fx.install();
        const host = "0.0.0.0";
        var handle: u64 = 0;
        var port: u32 = 0;
        const status = sa_std_net_tcp_listen(host.ptr, host.len, 0, &handle, &port);
        defer netGateClose(handle);
        var ok = netGateCheck("N23-loopback-entry", status, SA_STD_ERR_PERMISSION_DENIED);
        ok = netGateCheckBool("N23-loopback-entry", "no_handle", handle == 0) and ok;
        try std.testing.expect(ok);
    }
    {
        var fx = try NetGateFixture.create(.p1_listen_wild);
        defer fx.deinit();
        fx.install();
        const host = "0.0.0.0";
        var handle: u64 = 0;
        var port: u32 = 0;
        const status = sa_std_net_tcp_listen(host.ptr, host.len, 0, &handle, &port);
        defer netGateClose(handle);
        var ok = netGateCheck("N23-wildcard-entry", status, SA_STD_OK);
        ok = netGateCheckBool("N23-wildcard-entry", "bound_port_nonzero", port != 0) and ok;
        try std.testing.expect(ok);
    }
}

test "net-gate N24 udp_bind needs listen entry" {
    {
        var fx = try NetGateFixture.create(.p1);
        defer fx.deinit();
        fx.install();
        const host = "127.0.0.1";
        var handle: u64 = 0;
        const status = sa_std_net_udp_bind(host.ptr, host.len, 0, &handle);
        defer netGateClose(handle);
        var ok = netGateCheck("N24-connect-only", status, SA_STD_ERR_PERMISSION_DENIED);
        ok = netGateCheckBool("N24-connect-only", "no_handle", handle == 0) and ok;
        try std.testing.expect(ok);
    }
    {
        var fx = try NetGateFixture.create(.p1_listen);
        defer fx.deinit();
        fx.install();
        const host = "127.0.0.1";
        var handle: u64 = 0;
        const status = sa_std_net_udp_bind(host.ptr, host.len, 0, &handle);
        defer netGateClose(handle);
        var ok = netGateCheck("N24-listen-entry", status, SA_STD_OK);
        ok = netGateCheckBool("N24-listen-entry", "has_handle", handle != 0) and ok;
        try std.testing.expect(ok);
    }
}

test "net-gate N25 udp_send_to denied under listen-only grant" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const receiver = try netGateUdpBind("127.0.0.1");
    defer netGateClose(receiver.handle);
    try std.testing.expectEqual(SA_STD_OK, sa_std_net_udp_set_read_timeout(receiver.handle, 300_000_000));
    const sender = try netGateUdpBind("127.0.0.1");
    defer netGateClose(sender.handle);
    setup.deinit();

    var fx = try NetGateFixture.create(.p1_listen);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    const payload = "n25";
    var written: u64 = 0;
    const status = sa_std.sa_std_net_udp_send_to(sender.handle, payload.ptr, payload.len, host.ptr, host.len, receiver.port, &written);
    var ok = netGateCheck("N25", status, SA_STD_ERR_PERMISSION_DENIED);
    var buf: [16]u8 = undefined;
    const got = netGateUdpRecv(receiver.handle, &buf);
    std.debug.print("NETGATE N25 recv_status={d} recv_read={d}\n", .{ got.status, got.read });
    ok = netGateCheckBool("N25", "not_received", got.read == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N26 legacy unprefixed entry authorizes nothing" {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const listener = try netGateTcpListener();
    defer netGateClose(listener.handle);
    setup.deinit();

    var fx = try NetGateFixture.create(.p1_old);
    defer fx.deinit();
    fx.install();
    const host = "127.0.0.1";
    var client: u64 = 0;
    const connect_status = sa_std_net_tcp_connect_timeout(host.ptr, host.len, listener.port, 500_000_000, &client);
    defer netGateClose(client);
    var ok = netGateCheck("N26-connect", connect_status, SA_STD_ERR_PERMISSION_DENIED);
    var handle: u64 = 0;
    var port: u32 = 0;
    const listen_status = sa_std_net_tcp_listen(host.ptr, host.len, 0, &handle, &port);
    defer netGateClose(handle);
    ok = netGateCheck("N26-listen", listen_status, SA_STD_ERR_PERMISSION_DENIED) and ok;
    var udp_handle: u64 = 0;
    const bind_status = sa_std_net_udp_bind(host.ptr, host.len, 0, &udp_handle);
    defer netGateClose(udp_handle);
    ok = netGateCheck("N26-udp-bind", bind_status, SA_STD_ERR_PERMISSION_DENIED) and ok;
    try std.testing.expect(ok);
}


// ---------------------------------------------------------------------
// net-gate pg/mysql segment (muse 48308): the built-in PostgreSQL and
// MySQL clients dial directly, bypassing sa_std_net_*; their connect
// entries must pass the same connect-direction gate before DNS/dial.
// Deny probes target a closed loopback port: a gate-after-dial (or
// ungated) implementation answers the dial error (pg 7 / mysql -5),
// a gate-before-dial one answers permission denied (pg 10, the
// SA_STD_ERR_PERMISSION_DENIED of its status family; mysql -13, the
// negative-errno family of that surface) with no handle handed back.
// Allow probes assert the dial error itself, proving no false
// rejection. N37 (pg port overflow) runs last: pre-fix it panics on
// the u16 cast in safe modes instead of returning invalid argument.

const sa_pg_connect = @import("../sa_pg.zig").sa_pg_connect;
const sa_pg_close = @import("../sa_pg.zig").sa_pg_close;
const PG_ERR_INVALID = @import("../sa_pg.zig").ERR_INVALID;
const PG_ERR_NET = @import("../sa_pg.zig").ERR_NET;
const PG_ERR_PERMISSION_DENIED: i32 = 10;
const sa_mysql_connect = @import("../sa_mysql_client.zig").sa_mysql_connect;
const sa_mysql_close = @import("../sa_mysql_client.zig").sa_mysql_close;
const MYSQL_ERR_IO = @import("../sa_mysql_client.zig").SA_STD_ERR_IO;
const MYSQL_ERR_PERMISSION_DENIED: i32 = -13;

fn netGateClosedPort() !u32 {
    var setup = try NetGateFixture.create(.p2);
    defer setup.deinit();
    setup.install();
    const listener = try netGateTcpListener();
    setup.deinit();
    netGateClose(listener.handle);
    return listener.port;
}

fn netGatePgConnect(host: []const u8, port: u32, handle: *u64) i32 {
    const user = "netgate";
    const db = "netgate";
    return sa_pg_connect(host.ptr, host.len, port, user.ptr, user.len, null, 0, db.ptr, db.len, 300, 0, handle);
}

fn netGateMysqlConnect(host: []const u8, port: u32, handle: *u64) i32 {
    const user = "netgate";
    return sa_mysql_connect(host.ptr, host.len, port, user.ptr, user.len, null, 0, null, 0, handle);
}

test "net-gate N27 pg_connect denied under P0" {
    const port = try netGateClosedPort();
    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = netGatePgConnect("127.0.0.1", port, &handle);
    if (handle != 0) _ = sa_pg_close(handle);
    var ok = netGateCheck("N27", status, PG_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N27", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N28 pg_connect allowed under P1 reaches dial" {
    const port = try netGateClosedPort();
    var fx = try NetGateFixture.create(.p1);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = netGatePgConnect("127.0.0.1", port, &handle);
    if (handle != 0) _ = sa_pg_close(handle);
    var ok = netGateCheck("N28", status, PG_ERR_NET);
    ok = netGateCheckBool("N28", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N29 pg_connect denied under listen-only grant" {
    const port = try netGateClosedPort();
    var fx = try NetGateFixture.create(.p1_listen);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = netGatePgConnect("127.0.0.1", port, &handle);
    if (handle != 0) _ = sa_pg_close(handle);
    var ok = netGateCheck("N29", status, PG_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N29", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N30 pg_connect DNS oracle denied before resolution" {
    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = netGatePgConnect("net-gate-nonexistent.invalid", 5432, &handle);
    if (handle != 0) _ = sa_pg_close(handle);
    var ok = netGateCheck("N30", status, PG_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N30", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N31 pg_connect port 0 gates on default 5432" {
    var fx = try NetGateFixture.create(.p1_pg5432);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = netGatePgConnect("127.0.0.1", 0, &handle);
    if (handle != 0) _ = sa_pg_close(handle);
    std.debug.print("NETGATE N31 actual={d} not_permission_denied={}\n", .{ status, status != PG_ERR_PERMISSION_DENIED });
    try std.testing.expect(status != PG_ERR_PERMISSION_DENIED);
}

test "net-gate N32 mysql_connect denied under P0" {
    const port = try netGateClosedPort();
    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = netGateMysqlConnect("127.0.0.1", port, &handle);
    if (handle != 0) _ = sa_mysql_close(handle);
    var ok = netGateCheck("N32", status, MYSQL_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N32", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N33 mysql_connect allowed under P1 reaches dial" {
    const port = try netGateClosedPort();
    var fx = try NetGateFixture.create(.p1);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = netGateMysqlConnect("127.0.0.1", port, &handle);
    if (handle != 0) _ = sa_mysql_close(handle);
    // Dial failure hands back the error-carrying handle (documented
    // connect-failure contract); only the status proves the gate let
    // the call through to the dial.
    const ok = netGateCheck("N33", status, MYSQL_ERR_IO);
    try std.testing.expect(ok);
}

test "net-gate N34 mysql_connect denied under listen-only grant" {
    const port = try netGateClosedPort();
    var fx = try NetGateFixture.create(.p1_listen);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = netGateMysqlConnect("127.0.0.1", port, &handle);
    if (handle != 0) _ = sa_mysql_close(handle);
    var ok = netGateCheck("N34", status, MYSQL_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N34", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N35 mysql_connect DNS oracle denied before resolution" {
    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = netGateMysqlConnect("net-gate-nonexistent.invalid", 3306, &handle);
    if (handle != 0) _ = sa_mysql_close(handle);
    var ok = netGateCheck("N35", status, MYSQL_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N35", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N36 pg_connect port 0 denied under P0" {
    var fx = try NetGateFixture.create(.p0);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = netGatePgConnect("127.0.0.1", 0, &handle);
    if (handle != 0) _ = sa_pg_close(handle);
    var ok = netGateCheck("N36", status, PG_ERR_PERMISSION_DENIED);
    ok = netGateCheckBool("N36", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}

test "net-gate N37 pg_connect port over 65535 is invalid not truncated" {
    var fx = try NetGateFixture.create(.p2);
    defer fx.deinit();
    fx.install();
    var handle: u64 = 0;
    const status = netGatePgConnect("127.0.0.1", 70000, &handle);
    if (handle != 0) _ = sa_pg_close(handle);
    var ok = netGateCheck("N37", status, PG_ERR_INVALID);
    ok = netGateCheckBool("N37", "no_handle", handle == 0) and ok;
    try std.testing.expect(ok);
}
