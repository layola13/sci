//! Host policy bootstrap shared by every runtime root (Linux sa_std,
//! Windows sa_std_windows, wasm). Root-agnostic: imports only std, the
//! sio compat layer, the pure policy core and the scoped-fs binder, so
//! no platform root can drift into its own bootstrap semantics.
//!
//! Linux runs policyBootstrap from an .init_array constructor before
//! main (see sa_std/policy.zig). Targets without that guarantee
//! (Windows, wasm) install lazily on the first gated call through the
//! wrappers below; the install is idempotent and mutex-guarded.
//!
//! Environment contract (launcher-set, before guest code):
//!   SA_POLICY_ALLOW_ALL=1  explicit trusted host context
//!   SA_POLICY_JSON         scoped policy document
//!   SA_POLICY_FILE         scoped policy document path
//!   SA_POLICY_REQUIRED=1   refuse to run without a policy
//!   SA_POLICY_TOKENS_JSON  one-time tokens minted into the context
//!   SA_AUDIT_FILE          audit JSONL destination
//! With nothing set the process may start, but gated acquisitions deny.

const std = @import("std");
const builtin = @import("builtin");
const sio = @import("sio");
const sa_policy = @import("sa_policy.zig");

const is_linux = builtin.os.tag == .linux;
const is_windows = builtin.os.tag == .windows;
const is_wasm = builtin.cpu.arch.isWasm();

pub var policy_context_storage: ?*sa_policy.PolicyContext = null;

// Audit sink storage: a raw descriptor on POSIX targets (opened with
// O_APPEND in the constructor), an sio file on Windows.
const AuditSink = if (is_windows) sio.File else std.posix.fd_t;
var policy_audit_sink: ?AuditSink = null;

// fd is a POSIX descriptor number (2 for stderr, the audit fd
// otherwise). Windows has no such numbering here: only stderr reaches
// this helper there, and the audit sink writes via its sio.File.
fn writeRaw(fd: i32, text: []const u8) void {
    if (comptime is_wasm) return;
    if (comptime is_linux) {
        _ = std.os.linux.write(fd, text.ptr, text.len);
        return;
    }
    if (comptime is_windows) {
        sio.getStdErr().writeAll(text) catch {};
        return;
    }
    _ = std.c.write(fd, text.ptr, text.len);
}

pub fn policyBootstrapWriteStderr(text: []const u8) void {
    writeRaw(2, text);
}

pub fn policyAuditSink(line: []const u8) void {
    const sink = policy_audit_sink orelse return;
    if (comptime is_windows) {
        sink.writeAll(line) catch {};
    } else {
        writeRaw(sink, line);
    }
}

pub fn policyBootstrapFail(message: []const u8, code: u8) noreturn {
    policyBootstrapWriteStderr("[sa-policy] ");
    policyBootstrapWriteStderr(message);
    policyBootstrapWriteStderr("\n");
    std.process.exit(code);
}

fn policyEnvOwned(allocator: std.mem.Allocator, name: []const u8) ?[]u8 {
    return sio.getEnvVarOwned(allocator, name) catch null;
}

pub fn policyEnvFlag(allocator: std.mem.Allocator, name: []const u8) bool {
    const value = policyEnvOwned(allocator, name) orelse return false;
    defer allocator.free(value);
    return std.mem.eql(u8, value, "1");
}

pub fn installPolicyText(allocator: std.mem.Allocator, text: []const u8) void {
    installPolicyTextWithTrust(allocator, text, false);
}

fn openAuditSink(path: []const u8) void {
    if (comptime is_windows) {
        // Best-effort append: create if missing, seek to end. Unlike
        // POSIX O_APPEND this is not atomic against concurrent writers;
        // the audit sink is a single-process diagnostic channel.
        const file = sio.cwd().createFile(path, .{ .truncate = false }) catch return;
        const end = file.length() catch 0;
        file.seekTo(end) catch {};
        policy_audit_sink = file;
        sa_policy.installAuditSink(policyAuditSink);
        return;
    }
    var open_flags: std.posix.O = .{};
    // WASI's O struct has no ACCMODE/APPEND fields (access mode and
    // append live in fd rights/fdflags there); std.posix.openat maps
    // what exists. Audit-sink open stays best-effort on every target.
    if (comptime !is_wasm) {
        open_flags.ACCMODE = .WRONLY;
        open_flags.APPEND = true;
    }
    open_flags.CREAT = true;
    if (std.posix.openat(std.posix.AT.FDCWD, path, open_flags, @as(std.posix.mode_t, 0o644))) |fd| {
        policy_audit_sink = fd;
        sa_policy.installAuditSink(policyAuditSink);
    } else |_| {}
}

fn installPolicyTextWithTrust(allocator: std.mem.Allocator, text: []const u8, trusted_native: bool) void {
    const policy = sa_policy.parsePolicyJson(allocator, text) catch |err|
        policyBootstrapFail(@errorName(err), 2);

    var audit_path: ?[]u8 = policyEnvOwned(allocator, "SA_AUDIT_FILE");
    if (audit_path == null) {
        if (policy.audit_sink) |sink| {
            if (std.mem.startsWith(u8, sink, "file://")) {
                audit_path = allocator.dupe(u8, sink["file://".len..]) catch null;
            }
        }
    }
    if (audit_path) |path| {
        defer allocator.free(path);
        openAuditSink(path);
    }

    const context = allocator.create(sa_policy.PolicyContext) catch
        policyBootstrapFail("out of memory", 2);
    context.* = sa_policy.PolicyContext.init(allocator, 1, policy);
    context.trusted_native = trusted_native;
    @import("sa_std/fs_read_scope.zig").install(allocator, context) catch
        policyBootstrapFail("cannot bind scoped filesystem objects or read descriptors", 2);
    policy_context_storage = context;
    sa_policy.installContext(context);

    // One-time tokens delivered by the launcher (16_policy phase 1):
    // the host mints them after approval and hands them over through
    // SA_POLICY_TOKENS_JSON; they are minted into the root context
    // here, before main runs.
    if (policyEnvOwned(allocator, "SA_POLICY_TOKENS_JSON")) |tokens_text| {
        defer allocator.free(tokens_text);
        const specs = sa_policy.parseTokenSpecsJson(allocator, tokens_text) catch |err|
            policyBootstrapFail(@errorName(err), 2);
        defer sa_policy.freeTokenSpecs(allocator, specs);
        const now_ns: i64 = @intCast(std.Io.Clock.awake.now(sio.io()).toNanoseconds());
        sa_policy.mintTokenSpecs(context, allocator, specs, now_ns) catch
            policyBootstrapFail("out of memory", 2);
    }
}

var bootstrap_mu: std.atomic.Mutex = .unlocked;
var bootstrap_attempted: std.atomic.Value(bool) = .init(false);

pub var sigpipe_ignore_installed: bool = false;

pub fn applySigpipeIgnore() void {
    // NOTE: do NOT gate this on @hasDecl(std.posix.SIG, "PIPE") —
    // that is false on this Zig version (PIPE is an enum member, not
    // a declaration), which is exactly why the http server's earlier
    // attempt at this install (sa_http_server.zig) never took effect.
    if (comptime !is_linux) return;
    const act: std.posix.Sigaction = .{
        .handler = .{ .handler = std.posix.SIG.IGN },
        .mask = std.posix.sigemptyset(),
        .flags = 0,
    };
    std.posix.sigaction(std.posix.SIG.PIPE, &act, null);
}

pub fn installSigpipeIgnore() void {
    if (sigpipe_ignore_installed) return;
    sigpipe_ignore_installed = true;
    applySigpipeIgnore();
}

pub export fn sa_install_sigpipe_ignore() void {
    installSigpipeIgnore();
}

/// Idempotent, thread-safe policy install. On Linux the constructor
/// runs this before main; elsewhere the first gated call does. The
/// attempted flag is stored only after the install completes (still
/// under the mutex), so a racing gated call either waits for the
/// install or observes it finished — never a half-installed context.
pub fn policyBootstrap() callconv(.c) void {
    if (bootstrap_attempted.load(.acquire)) return;
    while (!bootstrap_mu.tryLock()) {
        std.Thread.yield() catch {};
    }
    defer bootstrap_mu.unlock();
    if (bootstrap_attempted.load(.acquire)) return;
    defer bootstrap_attempted.store(true, .release);
    installSigpipeIgnore();
    const allocator = std.heap.page_allocator;

    if (policyEnvFlag(allocator, "SA_POLICY_ALLOW_ALL")) {
        // Do not silently replace a scoped host policy with a stale broad flag.
        for ([_][]const u8{ "SA_POLICY_JSON", "SA_POLICY_FILE" }) |name| {
            if (policyEnvOwned(allocator, name)) |value| {
                allocator.free(value);
                policyBootstrapFail("explicit trusted mode conflicts with a supplied policy", 2);
            }
        }
        installPolicyTextWithTrust(allocator, "{\"permissions\":{\"net\":{\"mode\":\"allow\"},\"fs\":{\"mode\":\"allow\"},\"env\":{\"mode\":\"allow\"},\"run\":{\"mode\":\"allow\"},\"time\":{\"mode\":\"allow\"},\"random\":{\"mode\":\"allow\"}}}", true);
        policyBootstrapWriteStderr("[sa-policy] allow-all policy engaged via SA_POLICY_ALLOW_ALL (audit trace)\n");
        if (policy_audit_sink != null) {
            const now_ns: i64 = @intCast(std.Io.Clock.awake.now(sio.io()).toNanoseconds());
            const event = sa_policy.AuditEvent{ .context_id = 1, .category = .run, .resource = "SA_POLICY_ALLOW_ALL", .decision = "allow-all", .source = "env" };
            if (event.formatJsonLine(allocator, now_ns)) |line| {
                defer allocator.free(line);
                policyAuditSink(line);
            } else |_| {}
        }
        return;
    }

    if (policyEnvOwned(allocator, "SA_POLICY_JSON")) |json_text| {
        defer allocator.free(json_text);
        installPolicyText(allocator, json_text);
        return;
    }

    if (policyEnvOwned(allocator, "SA_POLICY_FILE")) |path| {
        defer allocator.free(path);
        var file = sio.cwd().openFile(path, .{}) catch
            policyBootstrapFail("SA_POLICY_FILE is set but cannot be opened", 2);
        defer file.close();
        const text = file.readToEndAlloc(allocator, 1 << 20) catch
            policyBootstrapFail("SA_POLICY_FILE cannot be read", 2);
        defer allocator.free(text);
        installPolicyText(allocator, text);
        return;
    }

    if (policyEnvOwned(allocator, "SA_POLICY_READ_FDS")) |v| {
        allocator.free(v);
        policyBootstrapFail("SA_POLICY_READ_FDS requires a scoped filesystem policy", 2);
    }
    if (policyEnvFlag(allocator, "SA_POLICY_REQUIRED")) {
        policyBootstrapFail("SA_POLICY_REQUIRED is set but no policy was provided (set SA_POLICY_JSON, SA_POLICY_FILE, or SA_POLICY_ALLOW_ALL=1)", 1);
    }

    if (policyEnvOwned(allocator, "SA_POLICY_TOKENS_JSON")) |tokens_text| {
        allocator.free(tokens_text);
        policyBootstrapFail("SA_POLICY_TOKENS_JSON is set but no policy was provided (tokens need a policy context to bind to)", 1);
    }
}

/// Per-resource gate with lazy bootstrap on targets that have no
/// pre-main constructor guarantee (Windows, wasm). On Linux the
/// constructor already ran; the attempted check makes this a no-op.
pub fn policyAllows(resource: sa_policy.Resource) bool {
    if (comptime !is_linux) policyBootstrap();
    const now_ns: i64 = @intCast(std.Io.Clock.awake.now(sio.io()).toNanoseconds());
    return sa_policy.gate(std.heap.page_allocator, resource, now_ns);
}

/// Ambient-authority gate (see sa_policy.allowsUnconfinedHostInterop)
/// with the same lazy bootstrap as policyAllows.
pub fn allowsUnconfinedHostInterop() bool {
    if (comptime !is_linux) policyBootstrap();
    return sa_policy.allowsUnconfinedHostInterop();
}
