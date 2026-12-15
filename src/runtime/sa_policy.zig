//! Runtime permission policy core (sala 16_policy, phase 1).
//!
//! Pure decision logic for the SA runtime permission system: policy
//! model, JSON configuration parsing, per-category CLI-override merge,
//! resource matchers, isolated policy contexts with narrowing-only
//! derivation, one-time authorization tokens, and audit events.
//!
//! This module performs no I/O and reads no clock: callers pass the
//! current time in, and callers emit the audit events decide() implies.
//! Interception wiring in the sa_std acquisition paths is a separate
//! step; nothing here is reachable from program code yet.

const std = @import("std");
const builtin = @import("builtin");

pub const Category = enum { net, fs, env, run, time, random };

pub const Mode = enum { allow, deny, allow_list, audit, ask };

pub const CategoryPolicy = struct {
    mode: Mode = .deny,
    /// net: "host:port" / "cidr:port" entries; env: key names;
    /// run: program paths. Unused for fs/time/random.
    allow: [][]u8 = &.{},
    /// fs only.
    read: [][]u8 = &.{},
    /// fs only.
    write: [][]u8 = &.{},

    pub fn deinit(self: *CategoryPolicy, allocator: std.mem.Allocator) void {
        for (self.allow) |entry| allocator.free(entry);
        allocator.free(self.allow);
        for (self.read) |entry| allocator.free(entry);
        allocator.free(self.read);
        for (self.write) |entry| allocator.free(entry);
        allocator.free(self.write);
        self.* = undefined;
    }

    fn clone(self: *const CategoryPolicy, allocator: std.mem.Allocator) !CategoryPolicy {
        return .{
            .mode = self.mode,
            .allow = try dupeStrings(allocator, self.allow),
            .read = try dupeStrings(allocator, self.read),
            .write = try dupeStrings(allocator, self.write),
        };
    }
};

pub const Policy = struct {
    net: CategoryPolicy = .{},
    fs: CategoryPolicy = .{},
    env: CategoryPolicy = .{},
    run: CategoryPolicy = .{},
    time: CategoryPolicy = .{},
    random: CategoryPolicy = .{},
    audit_sink: ?[]u8 = null,
    audit_events: [][]u8 = &.{},

    pub fn deinit(self: *Policy, allocator: std.mem.Allocator) void {
        self.net.deinit(allocator);
        self.fs.deinit(allocator);
        self.env.deinit(allocator);
        self.run.deinit(allocator);
        self.time.deinit(allocator);
        self.random.deinit(allocator);
        if (self.audit_sink) |sink| allocator.free(sink);
        for (self.audit_events) |entry| allocator.free(entry);
        allocator.free(self.audit_events);
        self.* = undefined;
    }

    pub fn categoryPolicy(self: *Policy, category: Category) *CategoryPolicy {
        return switch (category) {
            .net => &self.net,
            .fs => &self.fs,
            .env => &self.env,
            .run => &self.run,
            .time => &self.time,
            .random => &self.random,
        };
    }

    pub fn categoryPolicyConst(self: *const Policy, category: Category) *const CategoryPolicy {
        return switch (category) {
            .net => &self.net,
            .fs => &self.fs,
            .env => &self.env,
            .run => &self.run,
            .time => &self.time,
            .random => &self.random,
        };
    }

    pub fn clone(self: *const Policy, allocator: std.mem.Allocator) !Policy {
        var out = Policy{
            .net = try self.net.clone(allocator),
            .fs = try self.fs.clone(allocator),
            .env = try self.env.clone(allocator),
            .run = try self.run.clone(allocator),
            .time = try self.time.clone(allocator),
            .random = try self.random.clone(allocator),
            .audit_sink = if (self.audit_sink) |sink| try allocator.dupe(u8, sink) else null,
            .audit_events = try dupeStrings(allocator, self.audit_events),
        };
        errdefer out.deinit(allocator);
        return out;
    }
};

/// Per-category overrides from the higher-priority source (the command
/// line). A non-null category replaces the base category wholesale;
/// a null category inherits the base (design: merge is per category,
/// never per field).
pub const PolicyPatch = struct {
    net: ?CategoryPolicy = null,
    fs: ?CategoryPolicy = null,
    env: ?CategoryPolicy = null,
    run: ?CategoryPolicy = null,
    time: ?CategoryPolicy = null,
    random: ?CategoryPolicy = null,

    pub fn deinit(self: *PolicyPatch, allocator: std.mem.Allocator) void {
        if (self.net) |*cp| cp.deinit(allocator);
        if (self.fs) |*cp| cp.deinit(allocator);
        if (self.env) |*cp| cp.deinit(allocator);
        if (self.run) |*cp| cp.deinit(allocator);
        if (self.time) |*cp| cp.deinit(allocator);
        if (self.random) |*cp| cp.deinit(allocator);
        self.* = undefined;
    }
};

pub fn applyPatch(allocator: std.mem.Allocator, base: *const Policy, patch: *const PolicyPatch) !Policy {
    var out = try base.clone(allocator);
    errdefer out.deinit(allocator);
    if (patch.net) |*cp| {
        out.net.deinit(allocator);
        out.net = try cp.clone(allocator);
    }
    if (patch.fs) |*cp| {
        out.fs.deinit(allocator);
        out.fs = try cp.clone(allocator);
    }
    if (patch.env) |*cp| {
        out.env.deinit(allocator);
        out.env = try cp.clone(allocator);
    }
    if (patch.run) |*cp| {
        out.run.deinit(allocator);
        out.run = try cp.clone(allocator);
    }
    if (patch.time) |*cp| {
        out.time.deinit(allocator);
        out.time = try cp.clone(allocator);
    }
    if (patch.random) |*cp| {
        out.random.deinit(allocator);
        out.random = try cp.clone(allocator);
    }
    return out;
}

// ---------------------------------------------------------------------
// Resources and decisions

/// Direction of a net acquisition. Outbound connection establishment
/// (connect, connect_timeout family, udp connect/send_to) is .connect;
/// inbound binding (tcp listen, udp bind) is .listen. Allow-list
/// entries must carry the matching direction prefix
/// ("connect:host:port" / "listen:host:port"); unprefixed legacy
/// entries match nothing (strict invalidation, no compat period).
pub const NetDirection = enum { connect, listen };

pub const NetResource = struct { host: []const u8, port: u16, direction: NetDirection = .connect };
pub const FsResource = struct { path: []const u8, write: bool };

pub const Resource = union(enum) {
    net: NetResource,
    fs: FsResource,
    env: []const u8,
    run: []const u8,
    time,
    random,

    pub fn category(self: Resource) Category {
        return switch (self) {
            .net => .net,
            .fs => .fs,
            .env => .env,
            .run => .run,
            .time => .time,
            .random => .random,
        };
    }
};

pub const Decision = enum {
    allow,
    deny,
    /// Allowed, and the caller must write an audit event.
    allow_audit,
    /// Category mode is ask and phase 1 has no adjudication callback:
    /// denied, with an audit event recording the unhandled ask.
    deny_ask_unhandled,
};

pub fn decide(policy: *const Policy, resource: Resource) Decision {
    const cp = policy.categoryPolicyConst(resource.category());
    return switch (cp.mode) {
        .allow => .allow,
        .deny => .deny,
        .audit => .allow_audit,
        .ask => .deny_ask_unhandled,
        .allow_list => switch (resource) {
            .net => |net| if (netListAllows(cp.allow, net)) .allow else .deny,
            .fs => |fsr| blk: {
                const list = if (fsr.write) cp.write else cp.read;
                break :blk if (fsListAllows(list, fsr.path)) .allow else .deny;
            },
            .env => |key| if (stringListHas(cp.allow, key)) .allow else .deny,
            .run => |program| if (runListAllows(cp.allow, program)) .allow else .deny,
            .time, .random => .deny,
        },
    };
}

/// Canonical identity of a resource, used for one-time token binding
/// and as the audit event's resource field. Metadata only: for env this
/// is the key NAME, never the value.
pub fn resourceKey(allocator: std.mem.Allocator, resource: Resource) ![]u8 {
    return switch (resource) {
        .net => |net| try std.fmt.allocPrint(allocator, "{s}:{s}:{d}", .{ @tagName(net.direction), net.host, net.port }),
        .fs => |fsr| try std.fmt.allocPrint(allocator, "{s}:{s}", .{ if (fsr.write) "write" else "read", fsr.path }),
        .env => |key| try allocator.dupe(u8, key),
        .run => |program| try allocator.dupe(u8, program),
        .time => try allocator.dupe(u8, "time"),
        .random => try allocator.dupe(u8, "random"),
    };
}

// ---------------------------------------------------------------------
// Matchers

pub fn stringListHas(list: []const []const u8, value: []const u8) bool {
    for (list) |entry| {
        if (std.mem.eql(u8, entry, value)) return true;
    }
    return false;
}

// ---------------------------------------------------------------------
// Fs path normalization (muse 55177)
//
// Allow-list entries and requested paths are compared in a lexical
// normal form only; the grant itself is never widened and no I/O is
// performed (symlink resolution stays with the acquisition layer,
// e.g. the Linux openat2 bound-object scope). Normal form:
//   * "." and empty components drop, ".." pops the previous
//     component, so a request that lexically escapes the granted
//     prefix no longer matches it (previously "/srv/data/../secret"
//     matched the "/srv/data" grant by raw prefix).
//   * ".." at a POSIX/drive/root-relative anchor clamps at the root,
//     matching OS resolution; leading ".." of a relative path is
//     kept and must match the entry's leading ".." count exactly.
//   * Windows semantics (windows=true, the native Windows build and
//     win32 JS): backslash is a separator, ASCII case folds (drive
//     letter included), drive-absolute / drive-relative /
//     root-relative / UNC anchors stay distinct, "\\?\C:\..." and
//     "\\?\UNC\..." verbatim forms map to their plain anchors, the
//     "\\.\" device namespace matches nothing, and ".." that would
//     pop the UNC share is invalid (fail closed). POSIX semantics:
//     backslash is a filename character and case is significant, so
//     folding never widens a POSIX grant.
//   * An empty entry or path, or one containing NUL, matches
//     nothing (previously an empty entry matched every absolute
//     path by empty prefix).
// Allocation is scratch only (stack buffer, heap fallback); failure
// denies, never allows.

fn fsPathIsSep(c: u8, windows: bool) bool {
    return c == '/' or (windows and c == '\\');
}

fn fsPathLower(c: u8) u8 {
    return std.ascii.toLower(c);
}

const FsAnchor = enum { relative, absolute, drive_absolute, drive_relative, root_relative, unc };

/// Lexical normal form of `raw`, or null when the form is invalid
/// (empty, NUL, device namespace, UNC without share, ".." popping
/// the UNC share). Returned slice is owned by `allocator`.
fn normalizeFsPath(allocator: std.mem.Allocator, raw_in: []const u8, windows: bool) !?[]u8 {
    if (raw_in.len == 0) return null;
    if (std.mem.indexOfScalar(u8, raw_in, 0) != null) return null;
    var raw = raw_in;
    var force_unc = false;
    if (windows and raw.len >= 4 and fsPathIsSep(raw[0], true) and fsPathIsSep(raw[1], true) and raw[2] == '?' and fsPathIsSep(raw[3], true)) {
        const rest = raw[4..];
        if (rest.len >= 4 and std.ascii.eqlIgnoreCase(rest[0..3], "UNC") and fsPathIsSep(rest[3], true)) {
            force_unc = true;
            raw = rest[4..];
        } else if (rest.len >= 2 and std.ascii.isAlphabetic(rest[0]) and rest[1] == ':') {
            raw = rest;
        } else return null;
    }

    var anchor_kind: FsAnchor = .relative;
    var anchor: []const u8 = "";
    var rest: []const u8 = raw;
    if (windows and (force_unc or (raw.len >= 2 and fsPathIsSep(raw[0], true) and fsPathIsSep(raw[1], true)))) {
        // UNC: first two components are server and share, the anchor.
        var comps = std.array_list.Managed([]const u8).init(allocator);
        var it = std.mem.tokenizeAny(u8, raw, "/\\");
        while (it.next()) |comp| try comps.append(comp);
        if (comps.items.len < 2) return null;
        const server = comps.items[0];
        const share = comps.items[1];
        if (std.mem.eql(u8, server, ".") or std.mem.eql(u8, server, "?")) return null;
        anchor_kind = .unc;
        anchor = try std.fmt.allocPrint(allocator, "//{s}/{s}/", .{ server, share });
        return try finishNormalizeFsPath(allocator, anchor_kind, anchor, comps.items[2..], windows);
    }
    if (windows and raw.len >= 2 and std.ascii.isAlphabetic(raw[0]) and raw[1] == ':') {
        if (raw.len > 2 and fsPathIsSep(raw[2], true)) {
            anchor_kind = .drive_absolute;
            anchor = try std.fmt.allocPrint(allocator, "{c}:/", .{fsPathLower(raw[0])});
            rest = raw[2..];
        } else {
            anchor_kind = .drive_relative;
            anchor = try std.fmt.allocPrint(allocator, "{c}:", .{fsPathLower(raw[0])});
            rest = raw[2..];
        }
    } else if (raw.len > 0 and fsPathIsSep(raw[0], windows)) {
        anchor_kind = if (windows) .root_relative else .absolute;
        anchor = "/";
        rest = raw;
    }
    var comps = std.array_list.Managed([]const u8).init(allocator);
    if (windows) {
        var it = std.mem.tokenizeAny(u8, rest, "/\\");
        while (it.next()) |comp| try comps.append(comp);
    } else {
        var it = std.mem.tokenizeScalar(u8, rest, '/');
        while (it.next()) |comp| try comps.append(comp);
    }
    return try finishNormalizeFsPath(allocator, anchor_kind, anchor, comps.items, windows);
}

fn finishNormalizeFsPath(allocator: std.mem.Allocator, anchor_kind: FsAnchor, anchor: []const u8, comps: []const []const u8, windows: bool) !?[]u8 {
    var stack = std.array_list.Managed([]const u8).init(allocator);
    for (comps) |comp| {
        if (std.mem.eql(u8, comp, ".")) continue;
        if (std.mem.eql(u8, comp, "..")) {
            if (stack.items.len > 0 and !std.mem.eql(u8, stack.items[stack.items.len - 1], "..")) {
                _ = stack.pop();
            } else switch (anchor_kind) {
                .absolute, .drive_absolute, .root_relative => {}, // clamp at root
                .unc => return null, // never pop the share: fail closed
                .relative, .drive_relative => try stack.append(comp),
            }
            continue;
        }
        try stack.append(comp);
    }
    var total: usize = anchor.len;
    for (stack.items, 0..) |comp, i| total += comp.len + @intFromBool(i > 0);
    const out = try allocator.alloc(u8, total);
    var pos: usize = 0;
    @memcpy(out[pos..][0..anchor.len], anchor);
    pos += anchor.len;
    for (stack.items, 0..) |comp, i| {
        if (i > 0) {
            out[pos] = '/';
            pos += 1;
        }
        @memcpy(out[pos..][0..comp.len], comp);
        pos += comp.len;
    }
    if (windows) {
        for (out) |*c| c.* = fsPathLower(c.*);
    }
    return out;
}

fn leadingDotDots(norm: []const u8) usize {
    var rest = norm;
    // Skip a drive-relative anchor ("c:../x").
    if (rest.len >= 2 and rest[1] == ':') rest = rest[2..];
    var count: usize = 0;
    while (true) {
        if (std.mem.eql(u8, rest, "..")) return count + 1;
        if (std.mem.startsWith(u8, rest, "../")) {
            count += 1;
            rest = rest[3..];
        } else return count;
    }
}

/// Prefix match on normal forms. `entry` grants itself and anything
/// strictly underneath it, component-wise.
fn normalizedFsAllows(entry: []const u8, path: []const u8) bool {
    if (entry.len == 0) {
        // "." (the relative cwd) grants relative paths that do not
        // escape it; it never grants absolute or ".." paths.
        if (path.len == 0) return true;
        if (path[0] == '/') return false;
        if (path.len >= 2 and path[1] == ':') return false;
        return leadingDotDots(path) == 0;
    }
    if (std.mem.eql(u8, entry, path)) return true;
    if (!std.mem.startsWith(u8, path, entry)) return false;
    // A leading-".." entry grants only the same ".." depth: ".."
    // itself must not grant "../.." (the grandparent).
    const entry_dots = leadingDotDots(entry);
    if (entry_dots > 0 and leadingDotDots(path) != entry_dots) return false;
    if (entry[entry.len - 1] == '/') return true; // root anchors: "/", "c:/", "//srv/share/"
    if (entry.len == 2 and entry[1] == ':') {
        // Drive-relative cwd ("c:") grants "c:file" but neither the
        // drive-absolute "c:/file" nor an escaping "c:../file".
        return path.len > 2 and path[2] != '/' and leadingDotDots(path) == 0;
    }
    return path.len > entry.len and path[entry.len] == '/';
}

fn fsListAllowsAlloc(allocator: std.mem.Allocator, list: []const []const u8, path: []const u8, windows: bool) !bool {
    const path_norm = (try normalizeFsPath(allocator, path, windows)) orelse return false;
    for (list) |entry| {
        const entry_norm = (try normalizeFsPath(allocator, entry, windows)) orelse continue;
        if (normalizedFsAllows(entry_norm, path_norm)) return true;
    }
    return false;
}

/// `windows` selects Windows path semantics; the native wrapper
/// below passes the build target, tests/probes pass it explicitly.
pub fn fsListAllowsFor(list: []const []const u8, path: []const u8, windows: bool) bool {
    var buf: [8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    return fsListAllowsAlloc(fba.allocator(), list, path, windows) catch {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        return fsListAllowsAlloc(arena.allocator(), list, path, windows) catch false;
    };
}

pub fn fsListAllows(list: []const []const u8, path: []const u8) bool {
    return fsListAllowsFor(list, path, builtin.os.tag == .windows);
}

/// Public normal-form access for the bound-object acquisition layer
/// (fs_read_scope label alignment, muse 55204): the same lexical
/// normal form the fs matcher compares, so a label and a request
/// path that the matcher treats as one object also bind and suffix
/// as one object. Null means invalid (empty, NUL, device namespace,
/// UNC share escape); the caller must fail closed. Owned by
/// `allocator`.
pub fn normalizePathAlloc(allocator: std.mem.Allocator, raw: []const u8, windows: bool) !?[]u8 {
    return normalizeFsPath(allocator, raw, windows);
}

// ---------------------------------------------------------------------
// Run program-path normalization (muse 55204)
//
// A run grant names one program, so matching is normal-form
// EQUALITY, never prefix: "/bin/./sh", "/bin//sh" and
// "/usr/../bin/sh" are the granted "/bin/sh"; "/bin/bash" is not.
// Windows semantics fold separators and ASCII case exactly as the
// fs matcher does. Two forms stay distinct on purpose:
//   * a bare name ("sh", PATH-searched by the OS) never equals a
//     cwd-relative path ("./sh", "x/../sh"): different objects.
//   * no ".exe" (or PATHEXT) completion: "foo" does not match a
//     "foo.exe" grant. Which file an extensionless Windows spawn
//     actually runs is acquisition semantics, registered for a
//     ruling instead of guessed in the matcher.
// An empty or NUL-bearing entry/program matches nothing (previously
// an empty entry matched an empty program by exact equality).

fn runKeyAlloc(allocator: std.mem.Allocator, raw: []const u8, windows: bool) !?[]u8 {
    const norm = (try normalizeFsPath(allocator, raw, windows)) orelse return null;
    const bare = blk: {
        if (std.mem.eql(u8, raw, ".") or std.mem.eql(u8, raw, "..")) break :blk false;
        if (windows and raw.len >= 2 and std.ascii.isAlphabetic(raw[0]) and raw[1] == ':') break :blk false;
        for (raw) |c| if (fsPathIsSep(c, windows)) break :blk false;
        break :blk true;
    };
    const key = try allocator.alloc(u8, norm.len + 1);
    key[0] = if (bare) 1 else 2;
    @memcpy(key[1..], norm);
    return key;
}

fn runListAllowsAlloc(allocator: std.mem.Allocator, list: []const []const u8, program: []const u8, windows: bool) !bool {
    const prog_key = (try runKeyAlloc(allocator, program, windows)) orelse return false;
    for (list) |entry| {
        const entry_key = (try runKeyAlloc(allocator, entry, windows)) orelse continue;
        if (std.mem.eql(u8, entry_key, prog_key)) return true;
    }
    return false;
}

pub fn runListAllowsFor(list: []const []const u8, program: []const u8, windows: bool) bool {
    var buf: [8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    return runListAllowsAlloc(fba.allocator(), list, program, windows) catch {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        return runListAllowsAlloc(arena.allocator(), list, program, windows) catch false;
    };
}

pub fn runListAllows(list: []const []const u8, program: []const u8) bool {
    return runListAllowsFor(list, program, builtin.os.tag == .windows);
}

pub fn parseIpv4(text: []const u8) ?u32 {
    var parts = std.mem.splitScalar(u8, text, '.');
    var value: u32 = 0;
    var count: usize = 0;
    while (parts.next()) |part| {
        if (part.len == 0 or part.len > 3) return null;
        const octet = std.fmt.parseInt(u32, part, 10) catch return null;
        if (octet > 255) return null;
        value = (value << 8) | octet;
        count += 1;
    }
    if (count != 4) return null;
    if (parts.next() != null) return null;
    return value;
}

pub fn netEntryMatches(entry: []const u8, resource: NetResource) bool {
    // Direction prefix is mandatory: "connect:" entries authorize only
    // outbound acquisitions, "listen:" only inbound binds. Legacy
    // unprefixed entries are strictly invalid and match nothing.
    const prefix = switch (resource.direction) {
        .connect => "connect:",
        .listen => "listen:",
    };
    if (!std.mem.startsWith(u8, entry, prefix)) return false;
    const rest = entry[prefix.len..];
    const colon = std.mem.lastIndexOfScalar(u8, rest, ':') orelse return false;
    const entry_host = rest[0..colon];
    const entry_port = rest[colon + 1 ..];
    if (!std.mem.eql(u8, entry_port, "*")) {
        const port = std.fmt.parseInt(u32, entry_port, 10) catch return false;
        if (port != resource.port) return false;
    }
    if (std.mem.indexOfScalar(u8, entry_host, '/')) |slash| {
        // CIDR entry: only matches IPv4-literal resource hosts.
        const prefix_len = std.fmt.parseInt(u32, entry_host[slash + 1 ..], 10) catch return false;
        if (prefix_len > 32) return false;
        const network = parseIpv4(entry_host[0..slash]) orelse return false;
        const host_ip = parseIpv4(resource.host) orelse return false;
        if (prefix_len == 0) return true;
        const shift: u5 = @intCast(32 - prefix_len);
        return (network >> shift) == (host_ip >> shift);
    }
    return std.ascii.eqlIgnoreCase(entry_host, resource.host);
}

pub fn netListAllows(list: []const []const u8, resource: NetResource) bool {
    for (list) |entry| {
        if (netEntryMatches(entry, resource)) return true;
    }
    return false;
}

// ---------------------------------------------------------------------
// Narrowing (context derivation may only tighten)

pub fn modeNarrowsTo(child: Mode, parent: Mode) bool {
    if (child == .deny) return true;
    return switch (child) {
        .deny => unreachable,
        .allow_list => parent == .allow_list or parent == .audit or parent == .allow,
        .audit => parent == .audit or parent == .allow,
        .ask => parent == .ask,
        .allow => parent == .allow,
    };
}

pub fn listSubset(child: []const []const u8, parent: []const []const u8) bool {
    for (child) |entry| {
        if (!stringListHas(parent, entry)) return false;
    }
    return true;
}

fn fsEntriesSubsetAlloc(allocator: std.mem.Allocator, child: []const []const u8, parent: []const []const u8, windows: bool) !bool {
    // A child fs prefix narrows a parent prefix when its normal form
    // equals the parent's or lives strictly underneath it. Comparing
    // normal forms is load-bearing: a child entry "/srv/data/../secret"
    // must not derive from a "/srv/data" parent (muse 55177).
    for (child) |entry| {
        const entry_norm = (try normalizeFsPath(allocator, entry, windows)) orelse return false;
        var covered = false;
        for (parent) |parent_entry| {
            const parent_norm = (try normalizeFsPath(allocator, parent_entry, windows)) orelse continue;
            if (normalizedFsAllows(parent_norm, entry_norm)) covered = true;
        }
        if (!covered) return false;
    }
    return true;
}

pub fn fsEntriesSubsetFor(child: []const []const u8, parent: []const []const u8, windows: bool) bool {
    var buf: [8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    return fsEntriesSubsetAlloc(fba.allocator(), child, parent, windows) catch {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        return fsEntriesSubsetAlloc(arena.allocator(), child, parent, windows) catch false;
    };
}

pub fn fsEntriesSubset(child: []const []const u8, parent: []const []const u8) bool {
    return fsEntriesSubsetFor(child, parent, builtin.os.tag == .windows);
}

fn runEntriesSubsetAlloc(allocator: std.mem.Allocator, child: []const []const u8, parent: []const []const u8, windows: bool) !bool {
    // Derivation narrows on the same normal-form equality decide()
    // uses: a child "/bin/./sh" derives from a "/bin/sh" parent, a
    // child "./sh" never derives from a bare "sh" parent.
    for (child) |entry| {
        const entry_key = (try runKeyAlloc(allocator, entry, windows)) orelse return false;
        var covered = false;
        for (parent) |parent_entry| {
            const parent_key = (try runKeyAlloc(allocator, parent_entry, windows)) orelse continue;
            if (std.mem.eql(u8, entry_key, parent_key)) covered = true;
        }
        if (!covered) return false;
    }
    return true;
}

pub fn runEntriesSubsetFor(child: []const []const u8, parent: []const []const u8, windows: bool) bool {
    var buf: [8192]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    return runEntriesSubsetAlloc(fba.allocator(), child, parent, windows) catch {
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        return runEntriesSubsetAlloc(arena.allocator(), child, parent, windows) catch false;
    };
}

pub fn runEntriesSubset(child: []const []const u8, parent: []const []const u8) bool {
    return runEntriesSubsetFor(child, parent, builtin.os.tag == .windows);
}

pub fn categoryNarrowsTo(child: *const CategoryPolicy, parent: *const CategoryPolicy, category: Category) bool {
    if (!modeNarrowsTo(child.mode, parent.mode)) return false;
    if (child.mode == .allow_list and parent.mode == .allow_list) {
        if (category == .fs) {
            return fsEntriesSubset(child.read, parent.read) and fsEntriesSubset(child.write, parent.write);
        }
        if (category == .run) {
            return runEntriesSubset(child.allow, parent.allow);
        }
        return listSubset(child.allow, parent.allow);
    }
    return true;
}

pub fn policyNarrowsTo(child: *const Policy, parent: *const Policy) bool {
    inline for ([_]Category{ .net, .fs, .env, .run, .time, .random }) |category| {
        if (!categoryNarrowsTo(child.categoryPolicyConst(category), parent.categoryPolicyConst(category), category)) return false;
    }
    return true;
}

// ---------------------------------------------------------------------
// Contexts and one-time tokens

pub const Token = struct {
    category: Category,
    key: []u8,
    minted_ns: i64,
    ttl_ns: i64,

    fn deinit(self: *Token, allocator: std.mem.Allocator) void {
        allocator.free(self.key);
        self.* = undefined;
    }
};

pub const default_token_ttl_ns: i64 = 120 * std.time.ns_per_s;

pub const PolicyContext = struct {
    id: u64,
    /// Set by the trusted host only; a parsed policy, derived child or token
    /// does not implicitly authorize native code or unnamed OS descriptors.
    trusted_native: bool = false,
    /// Optional immutable host-owned object, not expressible in policy JSON.
    /// Child contexts get no implicit descriptor; hosts bind them explicitly.
    native_metadata_scope: ?struct {
        object: *anyopaque,
        release: *const fn (std.mem.Allocator, *anyopaque) void,
    } = null,
    /// muse 55272 bound-object ruling: one-time fs READ tokens bind
    /// to object identity (dev/mnt/inode/type), not to a path. The
    /// host bound layer (fs_read_scope on Linux) installs this
    /// resolver; it returns the identity key for the object the
    /// path currently names, or an error when there is no such
    /// object (then no read token can match: fail closed, and a
    /// legacy path-keyed read token no longer matches).
    /// Platforms without a bound layer (Windows, JS) leave this
    /// null and keep the path key; that residual is registered
    /// with the Windows bound-object item.
    fs_read_identity_key: ?*const fn (std.mem.Allocator, []const u8) anyerror![]u8 = null,
    /// muse 55322: same identity binding for fs WRITE tokens. The
    /// host bound layer installs this resolver on Linux; a legacy
    /// path-keyed write token no longer matches there. Platforms
    /// without a bound layer leave this null (registered residual).
    fs_write_identity_key: ?*const fn (std.mem.Allocator, []const u8) anyerror![]u8 = null,
    policy: Policy,
    tokens: std.array_list.Managed(Token),

    pub fn init(allocator: std.mem.Allocator, id: u64, policy: Policy) PolicyContext {
        return .{
            .id = id,
            .policy = policy,
            .tokens = std.array_list.Managed(Token).init(allocator),
        };
    }

    pub fn deinit(self: *PolicyContext, allocator: std.mem.Allocator) void {
        if (self.native_metadata_scope) |scope| scope.release(allocator, scope.object);
        self.policy.deinit(allocator);
        for (self.tokens.items) |*token| token.deinit(allocator);
        self.tokens.deinit();
        self.* = undefined;
    }

    /// Derive a child context. Fails with error.PolicyWidening unless
    /// the child policy narrows (or equals) this context's policy in
    /// every category: authority only ever flows downward.
    pub fn deriveChild(self: *const PolicyContext, allocator: std.mem.Allocator, id: u64, child_policy: Policy) !PolicyContext {
        if (!policyNarrowsTo(&child_policy, &self.policy)) return error.PolicyWidening;
        return PolicyContext.init(allocator, id, child_policy);
    }

    pub fn mintToken(self: *PolicyContext, allocator: std.mem.Allocator, category: Category, key: []const u8, now_ns: i64, ttl_ns: i64) !void {
        try self.tokens.append(.{
            .category = category,
            .key = try allocator.dupe(u8, key),
            .minted_ns = now_ns,
            .ttl_ns = ttl_ns,
        });
    }

    /// First matching call consumes the token (replay-proof). Expired
    /// tokens never match and are purged on sight.
    pub fn consumeToken(self: *PolicyContext, allocator: std.mem.Allocator, category: Category, key: []const u8, now_ns: i64) bool {
        var i: usize = 0;
        while (i < self.tokens.items.len) {
            const token = &self.tokens.items[i];
            if (now_ns > token.minted_ns + token.ttl_ns) {
                var expired = self.tokens.orderedRemove(i);
                expired.deinit(allocator);
                continue;
            }
            if (token.category == category and std.mem.eql(u8, token.key, key)) {
                var used = self.tokens.orderedRemove(i);
                used.deinit(allocator);
                return true;
            }
            i += 1;
        }
        return false;
    }

    /// Decide with the one-time-token layer: when the base policy
    /// allows (or audits) the call, the token is left untouched; when
    /// the base policy would deny it, a matching token allows exactly
    /// this one call and is consumed.
    pub fn decideWithTokens(self: *PolicyContext, allocator: std.mem.Allocator, resource: Resource, now_ns: i64) Decision {
        const base = decide(&self.policy, resource);
        if (base == .allow or base == .allow_audit) return base;
        const key = tokenKey(self, allocator, resource) orelse return base;
        defer allocator.free(key);
        if (self.consumeToken(allocator, resource.category(), key, now_ns)) return .allow;
        return base;
    }
};

// ---------------------------------------------------------------------
// Runtime gate state
//
// The host installs at most one active context (the deployment's
// current policy context) plus an audit sink. No installed context is
// uninitialized, not a trusted principal. Only the host may install a
// policy; clearing a context revokes authority for subsequent acquisitions.

pub var active_context: ?*PolicyContext = null;
pub var audit_sink: ?*const fn (line: []const u8) void = null;

pub fn installContext(context: *PolicyContext) void {
    active_context = context;
}

pub fn clearContext() void {
    active_context = null;
}

/// Native libraries, raw OS descriptors, process-global mutation and native
/// launch with an inherited host environment cannot be confined by an ordinary
/// managed resource grant. Only the explicit host bootstrap may introduce
/// this ambient authority, never a guest policy or a token. This is not an exported guest capability.
pub fn allowsUnconfinedHostInterop() bool {
    return hostInteropInContext(active_context orelse return false);
}

/// Use together with a resource gate when both decisions must see the same
/// context. The caller must keep this host-owned context live, as for gate().
pub fn hostInteropInContext(context: *const PolicyContext) bool {
    if (!context.trusted_native) return false;
    inline for (.{ Category.net, .fs, .env, .run, .time, .random }) |category| {
        if (context.policy.categoryPolicyConst(category).mode != .allow) return false;
    }
    return true;
}

pub fn installAuditSink(sink: ?*const fn (line: []const u8) void) void {
    audit_sink = sink;
}

fn emitAudit(allocator: std.mem.Allocator, context: *const PolicyContext, resource: Resource, decision_text: []const u8, source: []const u8, now_ns: i64) void {
    const sink = audit_sink orelse return;
    const key = resourceKey(allocator, resource) catch return;
    defer allocator.free(key);
    const event = AuditEvent{
        .context_id = context.id,
        .category = resource.category(),
        .resource = key,
        .decision = decision_text,
        .source = source,
    };
    const line = event.formatJsonLine(allocator, now_ns) catch return;
    defer allocator.free(line);
    sink(line);
}

/// The interception entry point used by sa_std acquisition paths.
/// Emits audit events for denials, audited allows, unhandled asks,
/// and token consumption; plain policy allows stay silent.
pub fn gate(allocator: std.mem.Allocator, resource: Resource, now_ns: i64) bool {
    return gateInContext(active_context orelse return false, allocator, resource, now_ns);
}

/// The key a one-time token must carry to authorize `resource`.
/// Fs reads with an installed identity resolver bind to the object
/// (muse 55272); everything else keeps the resource key. Null means
/// no token can match this call.
fn tokenKey(context: *const PolicyContext, allocator: std.mem.Allocator, resource: Resource) ?[]u8 {
    switch (resource) {
        .fs => |fsr| {
            const resolver = if (fsr.write) context.fs_write_identity_key else context.fs_read_identity_key;
            if (resolver) |resolve|
                return resolve(allocator, fsr.path) catch null;
        },
        else => {},
    }
    return resourceKey(allocator, resource) catch null;
}

/// Keep one authority snapshot for an operation's decision and object lookup.
pub fn gateInContext(context: *PolicyContext, allocator: std.mem.Allocator, resource: Resource, now_ns: i64) bool {
    const base = decide(&context.policy, resource);
    switch (base) {
        .allow => return true,
        .allow_audit => {
            emitAudit(allocator, context, resource, "allow", "policy-audit", now_ns);
            return true;
        },
        .deny, .deny_ask_unhandled => {
            const key = tokenKey(context, allocator, resource);
            defer if (key) |owned| allocator.free(owned);
            if (key) |key_text| {
                if (context.consumeToken(allocator, resource.category(), key_text, now_ns)) {
                    emitAudit(allocator, context, resource, "allow", "token", now_ns);
                    return true;
                }
            }
            emitAudit(allocator, context, resource, "deny", if (base == .deny_ask_unhandled) "ask-unhandled" else "policy", now_ns);
            return false;
        },
    }
}

// ---------------------------------------------------------------------
// Audit events

pub const AuditEvent = struct {
    context_id: u64,
    category: Category,
    resource: []const u8,
    decision: []const u8,
    source: []const u8,

    /// One JSON object per line (JSONL), same style as the toolchain's
    /// structured diagnostics. Metadata only, by construction of the
    /// resource keys.
    pub fn formatJsonLine(self: AuditEvent, allocator: std.mem.Allocator, ts_ns: i64) ![]u8 {
        const escaped = try escapeJson(allocator, self.resource);
        defer allocator.free(escaped);
        return try std.fmt.allocPrint(allocator, "{{\"ts_ns\":{d},\"context\":{d},\"category\":\"{s}\",\"resource\":\"{s}\",\"decision\":\"{s}\",\"source\":\"{s}\"}}\n", .{ ts_ns, self.context_id, @tagName(self.category), escaped, self.decision, self.source });
    }
};

pub fn escapeJson(allocator: std.mem.Allocator, text: []const u8) ![]u8 {
    var out = std.array_list.Managed(u8).init(allocator);
    errdefer out.deinit();
    for (text) |byte| {
        switch (byte) {
            '"' => try out.appendSlice("\\\""),
            '\\' => try out.appendSlice("\\\\"),
            '\n' => try out.appendSlice("\\n"),
            '\r' => try out.appendSlice("\\r"),
            '\t' => try out.appendSlice("\\t"),
            0x00...0x08, 0x0b, 0x0c, 0x0e...0x1f => {
                const hex = try std.fmt.allocPrint(allocator, "\\u{x:0>4}", .{byte});
                defer allocator.free(hex);
                try out.appendSlice(hex);
            },
            else => try out.append(byte),
        }
    }
    return try out.toOwnedSlice();
}

// ---------------------------------------------------------------------
// JSON configuration parsing (strict: unknown keys are errors, a typo
// in a security policy must never silently change its meaning)

pub fn jsonString(value: std.json.Value) ![]const u8 {
    return switch (value) {
        .string => |text| text,
        else => error.InvalidPolicy,
    };
}

pub fn jsonObject(value: std.json.Value) !std.json.ObjectMap {
    return switch (value) {
        .object => |object| object,
        else => error.InvalidPolicy,
    };
}

pub fn collectJsonStrings(allocator: std.mem.Allocator, value: ?std.json.Value) ![][]u8 {
    const array = switch (value orelse return error.InvalidPolicy) {
        .array => |items| items,
        else => return error.InvalidPolicy,
    };
    var out = std.array_list.Managed([]u8).init(allocator);
    errdefer {
        for (out.items) |item| allocator.free(item);
        out.deinit();
    }
    for (array.items) |item| {
        try out.append(try allocator.dupe(u8, try jsonString(item)));
    }
    return try out.toOwnedSlice();
}

pub fn parseMode(text: []const u8) !Mode {
    if (std.mem.eql(u8, text, "allow")) return .allow;
    if (std.mem.eql(u8, text, "deny")) return .deny;
    if (std.mem.eql(u8, text, "allow-list")) return .allow_list;
    if (std.mem.eql(u8, text, "audit")) return .audit;
    if (std.mem.eql(u8, text, "ask")) return .ask;
    return error.InvalidPolicy;
}

pub fn parseCategoryPolicy(allocator: std.mem.Allocator, value: std.json.Value, category: Category) !CategoryPolicy {
    const object = try jsonObject(value);
    var result = CategoryPolicy{};
    errdefer result.deinit(allocator);
    var has_lists = false;
    var it = object.iterator();
    while (it.next()) |entry| {
        const key = entry.key_ptr.*;
        if (std.mem.eql(u8, key, "mode")) {
            result.mode = try parseMode(try jsonString(entry.value_ptr.*));
        } else if (std.mem.eql(u8, key, "allow")) {
            if (category == .fs or category == .time or category == .random) return error.InvalidPolicy;
            result.allow = try collectJsonStrings(allocator, entry.value_ptr.*);
            has_lists = true;
        } else if (std.mem.eql(u8, key, "read")) {
            if (category != .fs) return error.InvalidPolicy;
            result.read = try collectJsonStrings(allocator, entry.value_ptr.*);
            has_lists = true;
        } else if (std.mem.eql(u8, key, "write")) {
            if (category != .fs) return error.InvalidPolicy;
            result.write = try collectJsonStrings(allocator, entry.value_ptr.*);
            has_lists = true;
        } else {
            return error.InvalidPolicy;
        }
    }
    // A category that lists resources but names no mode is an
    // allow-list; an explicit mode always wins.
    if (has_lists and object.get("mode") == null) result.mode = .allow_list;
    return result;
}

pub fn parsePolicyJson(allocator: std.mem.Allocator, text: []const u8) !Policy {
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, text, .{});
    defer parsed.deinit();
    const root = try jsonObject(parsed.value);
    var policy = Policy{};
    errdefer policy.deinit(allocator);
    var it = root.iterator();
    while (it.next()) |entry| {
        const key = entry.key_ptr.*;
        if (std.mem.eql(u8, key, "permissions")) {
            const permissions = try jsonObject(entry.value_ptr.*);
            var pit = permissions.iterator();
            while (pit.next()) |category_entry| {
                const name = category_entry.key_ptr.*;
                const category = categoryFromName(name) orelse return error.InvalidPolicy;
                const parsed_policy = try parseCategoryPolicy(allocator, category_entry.value_ptr.*, category);
                var slot = policy.categoryPolicy(category);
                slot.deinit(allocator);
                slot.* = parsed_policy;
            }
        } else if (std.mem.eql(u8, key, "audit")) {
            const audit = try jsonObject(entry.value_ptr.*);
            var ait = audit.iterator();
            while (ait.next()) |audit_entry| {
                if (std.mem.eql(u8, audit_entry.key_ptr.*, "sink")) {
                    policy.audit_sink = try allocator.dupe(u8, try jsonString(audit_entry.value_ptr.*));
                } else if (std.mem.eql(u8, audit_entry.key_ptr.*, "events")) {
                    policy.audit_events = try collectJsonStrings(allocator, audit_entry.value_ptr.*);
                } else {
                    return error.InvalidPolicy;
                }
            }
        } else {
            return error.InvalidPolicy;
        }
    }
    return policy;
}

pub const TokenSpec = struct {
    category: Category,
    key: []const u8,
    ttl_ns: i64 = default_token_ttl_ns,
};

/// Strict parser for the SA_POLICY_TOKENS_JSON surface:
/// [{"category":"fs","key":"read:/abs/path","ttl_s":120}, ...]
/// ttl_s is optional (1..3600); anything unknown is InvalidPolicy.
pub fn parseTokenSpecsJson(allocator: std.mem.Allocator, text: []const u8) ![]TokenSpec {
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, text, .{});
    defer parsed.deinit();
    if (parsed.value != .array) return error.InvalidPolicy;
    var specs = std.array_list.Managed(TokenSpec).init(allocator);
    errdefer {
        for (specs.items) |spec| allocator.free(spec.key);
        specs.deinit();
    }
    for (parsed.value.array.items) |item| {
        const object = try jsonObject(item);
        var category: ?Category = null;
        var key: ?[]const u8 = null;
        var ttl_ns: i64 = default_token_ttl_ns;
        var it = object.iterator();
        while (it.next()) |entry| {
            if (std.mem.eql(u8, entry.key_ptr.*, "category")) {
                category = categoryFromName(try jsonString(entry.value_ptr.*)) orelse return error.InvalidPolicy;
            } else if (std.mem.eql(u8, entry.key_ptr.*, "key")) {
                key = try jsonString(entry.value_ptr.*);
            } else if (std.mem.eql(u8, entry.key_ptr.*, "ttl_s")) {
                if (entry.value_ptr.* != .integer) return error.InvalidPolicy;
                const seconds = entry.value_ptr.integer;
                if (seconds < 1 or seconds > 3600) return error.InvalidPolicy;
                ttl_ns = seconds * std.time.ns_per_s;
            } else {
                return error.InvalidPolicy;
            }
        }
        const cat = category orelse return error.InvalidPolicy;
        const k = key orelse return error.InvalidPolicy;
        if (k.len == 0 or k.len > 4096) return error.InvalidPolicy;
        try specs.append(.{ .category = cat, .key = try allocator.dupe(u8, k), .ttl_ns = ttl_ns });
    }
    return try specs.toOwnedSlice();
}

pub fn freeTokenSpecs(allocator: std.mem.Allocator, specs: []TokenSpec) void {
    for (specs) |spec| allocator.free(spec.key);
    allocator.free(specs);
}

/// Mints every spec into the context (the host-side approval already
/// happened wherever the specs came from; this is the delivery step).
pub fn mintTokenSpecs(context: *PolicyContext, allocator: std.mem.Allocator, specs: []const TokenSpec, now_ns: i64) !void {
    for (specs) |spec| {
        try context.mintToken(allocator, spec.category, spec.key, now_ns, spec.ttl_ns);
    }
}

pub fn categoryFromName(name: []const u8) ?Category {
    inline for ([_]Category{ .net, .fs, .env, .run, .time, .random }) |category| {
        if (std.mem.eql(u8, name, @tagName(category))) return category;
    }
    return null;
}

pub fn dupeStrings(allocator: std.mem.Allocator, items: []const []const u8) ![][]u8 {
    var out = std.array_list.Managed([]u8).init(allocator);
    errdefer {
        for (out.items) |item| allocator.free(item);
        out.deinit();
    }
    for (items) |item| try out.append(try allocator.dupe(u8, item));
    return try out.toOwnedSlice();
}

// ---------------------------------------------------------------------
// Tests

test "policy tokens json: parse, mint, consume once" {
    const allocator = std.testing.allocator;
    const specs = try parseTokenSpecsJson(allocator, "[{\"category\":\"fs\",\"key\":\"read:/tmp/x\",\"ttl_s\":60}]");
    defer freeTokenSpecs(allocator, specs);
    try std.testing.expectEqual(@as(usize, 1), specs.len);
    try std.testing.expectEqual(Category.fs, specs[0].category);
    try std.testing.expectEqual(@as(i64, 60 * std.time.ns_per_s), specs[0].ttl_ns);

    var policy = try parsePolicyJson(allocator, "{\"permissions\":{\"fs\":{\"mode\":\"ask\"}}}");
    defer policy.deinit(allocator);
    var context = PolicyContext.init(allocator, 7, policy);
    defer context.deinit(allocator);
    try mintTokenSpecs(&context, allocator, specs, 1000);
    // ask -> deny without a token for other resources
    try std.testing.expectEqual(Decision.deny_ask_unhandled, context.decideWithTokens(allocator, .{ .fs = .{ .path = "/tmp/y", .write = false } }, 2000));
    // token allows exactly once
    try std.testing.expectEqual(Decision.allow, context.decideWithTokens(allocator, .{ .fs = .{ .path = "/tmp/x", .write = false } }, 2000));
    try std.testing.expectEqual(Decision.deny_ask_unhandled, context.decideWithTokens(allocator, .{ .fs = .{ .path = "/tmp/x", .write = false } }, 2000));
}

test "policy tokens json: strict shape" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.InvalidPolicy, parseTokenSpecsJson(allocator, "{}"));
    try std.testing.expectError(error.InvalidPolicy, parseTokenSpecsJson(allocator, "[{\"category\":\"bogus\",\"key\":\"x\"}]"));
    try std.testing.expectError(error.InvalidPolicy, parseTokenSpecsJson(allocator, "[{\"category\":\"fs\"}]"));
    try std.testing.expectError(error.InvalidPolicy, parseTokenSpecsJson(allocator, "[{\"category\":\"fs\",\"key\":\"x\",\"ttl_s\":0}]"));
    try std.testing.expectError(error.InvalidPolicy, parseTokenSpecsJson(allocator, "[{\"category\":\"fs\",\"key\":\"x\",\"extra\":1}]"));
}

test "policy: absent categories default to deny" {
    const allocator = std.testing.allocator;
    var policy = try parsePolicyJson(allocator, "{}");
    defer policy.deinit(allocator);
    try std.testing.expectEqual(Decision.deny, decide(&policy, .{ .env = "HOME" }));
    try std.testing.expectEqual(Decision.deny, decide(&policy, .time));
}

test "policy: design-draft config parses and decides per category" {
    const allocator = std.testing.allocator;
    const text =
        \\{ "permissions": {
        \\  "net":    { "mode": "allow-list", "allow": ["connect:api.bank.com:443", "connect:10.0.0.0/8:*", "listen:127.0.0.1:8080", "legacy.example.com:443"] },
        \\  "fs":     { "read": ["/data/inbox"], "write": ["/data/outbox"] },
        \\  "env":    { "allow": ["APP_ENV", "TZ"] },
        \\  "run":    { "mode": "deny" },
        \\  "time":   { "mode": "allow" },
        \\  "random": { "mode": "audit" }
        \\}, "audit": { "sink": "file:///var/log/sa-audit.jsonl", "events": ["deny", "ask"] } }
    ;
    var policy = try parsePolicyJson(allocator, text);
    defer policy.deinit(allocator);
    try std.testing.expectEqual(Decision.allow, decide(&policy, .{ .net = .{ .host = "api.bank.com", .port = 443 } }));
    try std.testing.expectEqual(Decision.deny, decide(&policy, .{ .net = .{ .host = "api.bank.com", .port = 80 } }));
    try std.testing.expectEqual(Decision.allow, decide(&policy, .{ .net = .{ .host = "10.3.4.5", .port = 9999 } }));
    try std.testing.expectEqual(Decision.deny, decide(&policy, .{ .net = .{ .host = "11.0.0.1", .port = 80 } }));
    // Direction isolation: connect grants never authorize binds and
    // listen grants never authorize outbound connections.
    try std.testing.expectEqual(Decision.deny, decide(&policy, .{ .net = .{ .host = "api.bank.com", .port = 443, .direction = .listen } }));
    try std.testing.expectEqual(Decision.allow, decide(&policy, .{ .net = .{ .host = "127.0.0.1", .port = 8080, .direction = .listen } }));
    try std.testing.expectEqual(Decision.deny, decide(&policy, .{ .net = .{ .host = "127.0.0.1", .port = 8080 } }));
    // Legacy unprefixed entries are strictly invalid in both directions.
    try std.testing.expectEqual(Decision.deny, decide(&policy, .{ .net = .{ .host = "legacy.example.com", .port = 443 } }));
    try std.testing.expectEqual(Decision.deny, decide(&policy, .{ .net = .{ .host = "legacy.example.com", .port = 443, .direction = .listen } }));
    try std.testing.expectEqual(Decision.allow, decide(&policy, .{ .fs = .{ .path = "/data/inbox/a.txt", .write = false } }));
    try std.testing.expectEqual(Decision.deny, decide(&policy, .{ .fs = .{ .path = "/data/inbox2/a.txt", .write = false } }));
    try std.testing.expectEqual(Decision.deny, decide(&policy, .{ .fs = .{ .path = "/data/inbox/a.txt", .write = true } }));
    try std.testing.expectEqual(Decision.allow, decide(&policy, .{ .env = "TZ" }));
    try std.testing.expectEqual(Decision.deny, decide(&policy, .{ .env = "SECRET_KEY" }));
    try std.testing.expectEqual(Decision.deny, decide(&policy, .{ .run = "/bin/sh" }));
    try std.testing.expectEqual(Decision.allow, decide(&policy, .time));
    try std.testing.expectEqual(Decision.allow_audit, decide(&policy, .random));
    try std.testing.expectEqualStrings("file:///var/log/sa-audit.jsonl", policy.audit_sink.?);
}

test "policy: unknown category, mode, or field is an error, never a silent default" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.InvalidPolicy, parsePolicyJson(allocator, "{\"permissions\":{\"netx\":{\"mode\":\"allow\"}}}"));
    try std.testing.expectError(error.InvalidPolicy, parsePolicyJson(allocator, "{\"permissions\":{\"net\":{\"mode\":\"permit\"}}}"));
    try std.testing.expectError(error.InvalidPolicy, parsePolicyJson(allocator, "{\"permissions\":{\"env\":{\"reads\":[\"X\"]}}}"));
    try std.testing.expectError(error.InvalidPolicy, parsePolicyJson(allocator, "{\"permissionz\":{}}"));
}

test "policy: CLI patch replaces whole categories only" {
    const allocator = std.testing.allocator;
    var base = try parsePolicyJson(allocator, "{\"permissions\":{\"env\":{\"allow\":[\"A\"]},\"net\":{\"mode\":\"deny\"}}}");
    defer base.deinit(allocator);
    var patch = PolicyPatch{};
    defer patch.deinit(allocator);
    patch.env = .{ .mode = .allow_list, .allow = try dupeStrings(allocator, &.{"B"}) };
    var merged = try applyPatch(allocator, &base, &patch);
    defer merged.deinit(allocator);
    try std.testing.expectEqual(Decision.deny, decide(&merged, .{ .env = "A" }));
    try std.testing.expectEqual(Decision.allow, decide(&merged, .{ .env = "B" }));
    try std.testing.expectEqual(Decision.deny, decide(&merged, .{ .net = .{ .host = "x", .port = 1 } }));
}

test "policy: one-time token allows exactly one matching call" {
    const allocator = std.testing.allocator;
    const policy = try parsePolicyJson(allocator, "{}");
    var ctx = PolicyContext.init(allocator, 7, policy);
    defer ctx.deinit(allocator);
    try ctx.mintToken(allocator, .env, "OPENAI_API_KEY", 1_000, default_token_ttl_ns);
    try std.testing.expectEqual(Decision.allow, ctx.decideWithTokens(allocator, .{ .env = "OPENAI_API_KEY" }, 2_000));
    try std.testing.expectEqual(Decision.deny, ctx.decideWithTokens(allocator, .{ .env = "OPENAI_API_KEY" }, 3_000));
    // A token minted for one resource never covers another.
    try ctx.mintToken(allocator, .env, "OTHER", 1_000, default_token_ttl_ns);
    try std.testing.expectEqual(Decision.deny, ctx.decideWithTokens(allocator, .{ .env = "OPENAI_API_KEY" }, 2_000));
    // Expired tokens do not match.
    try ctx.mintToken(allocator, .env, "LATE", 1_000, 500);
    try std.testing.expectEqual(Decision.deny, ctx.decideWithTokens(allocator, .{ .env = "LATE" }, 2_000));
}

test "policy: context derivation may only narrow" {
    const allocator = std.testing.allocator;
    const parent_policy = try parsePolicyJson(allocator, "{\"permissions\":{\"fs\":{\"read\":[\"/data\"],\"write\":[]},\"net\":{\"mode\":\"deny\"}}}");
    var parent = PolicyContext.init(allocator, 1, parent_policy);
    defer parent.deinit(allocator);

    const child_policy = try parsePolicyJson(allocator, "{\"permissions\":{\"fs\":{\"read\":[\"/data/inbox\"],\"write\":[]},\"net\":{\"mode\":\"deny\"}}}");
    var child = try parent.deriveChild(allocator, 2, child_policy);
    defer child.deinit(allocator);
    try std.testing.expectEqual(Decision.allow, decide(&child.policy, .{ .fs = .{ .path = "/data/inbox/x", .write = false } }));
    try std.testing.expectEqual(Decision.deny, decide(&child.policy, .{ .fs = .{ .path = "/data/other", .write = false } }));

    // muse 55177: lexical path normalization. ".." must not escape a
    // grant, in requests or in derived child entries; Windows forms
    // (backslash/drive/UNC/case) match only under Windows semantics,
    // POSIX case and backslash stay significant.
    try std.testing.expect(!fsListAllowsFor(&.{"/srv/data"}, "/srv/data/../secret", false));
    try std.testing.expect(fsListAllowsFor(&.{"/srv/data"}, "/srv//./data/sub/../file", false));
    try std.testing.expect(!fsListAllowsFor(&.{"/srv/data"}, "/SRV/DATA/file", false));
    try std.testing.expect(!fsListAllowsFor(&.{"/srv/data"}, "/srv/data\\file", false));
    try std.testing.expect(!fsListAllowsFor(&.{""}, "/etc/passwd", false));
    try std.testing.expect(fsListAllowsFor(&.{"C:\\data"}, "c:/DATA/File", true));
    try std.testing.expect(!fsListAllowsFor(&.{"C:/data"}, "C:/data/../secret", true));
    try std.testing.expect(fsListAllowsFor(&.{"\\\\server\\share\\data"}, "//SERVER/share/data/file", true));
    try std.testing.expect(!fsListAllowsFor(&.{"C:\\data"}, "C:data\\file", true));
    try std.testing.expect(!fsEntriesSubsetFor(&.{"/srv/data/../secret"}, &.{"/srv/data"}, false));
    try std.testing.expect(fsEntriesSubsetFor(&.{"/srv/./data/inbox"}, &.{"/srv/data"}, false));
    // muse 55204: run grants match on normal-form equality.
    try std.testing.expect(runListAllowsFor(&.{"/bin/sh"}, "/bin/./sh", false));
    try std.testing.expect(runListAllowsFor(&.{"/bin/sh"}, "/usr/../bin/sh", false));
    try std.testing.expect(!runListAllowsFor(&.{"/bin/sh"}, "/bin/SH", false));
    try std.testing.expect(!runListAllowsFor(&.{"sh"}, "./sh", false));
    try std.testing.expect(!runListAllowsFor(&.{"./sh"}, "sh", false));
    try std.testing.expect(runListAllowsFor(&.{"C:\\Tools\\Foo.exe"}, "c:/tools/foo.exe", true));
    try std.testing.expect(!runListAllowsFor(&.{"C:\\tools\\foo.exe"}, "C:\\tools\\foo", true));
    try std.testing.expect(runEntriesSubsetFor(&.{"/bin/./sh"}, &.{"/bin/sh"}, false));
    try std.testing.expect(!runEntriesSubsetFor(&.{"./sh"}, &.{"sh"}, false));
    var widening = try parsePolicyJson(allocator, "{\"permissions\":{\"net\":{\"mode\":\"allow\"}}}");
    defer widening.deinit(allocator);
    try std.testing.expectError(error.PolicyWidening, parent.deriveChild(allocator, 3, widening));
}

test "policy: audit event renders as one JSON line with escaped resource" {
    const allocator = std.testing.allocator;
    const event = AuditEvent{ .context_id = 3, .category = .env, .resource = "WEIRD\"KEY", .decision = "deny", .source = "policy" };
    const line = try event.formatJsonLine(allocator, 42);
    defer allocator.free(line);
    try std.testing.expect(std.mem.indexOf(u8, line, "\"resource\":\"WEIRD\\\"KEY\"") != null);
    try std.testing.expect(std.mem.endsWith(u8, line, "\n"));
}

var captured_audit: std.array_list.Managed([]u8) = undefined;
var captured_allocator: std.mem.Allocator = undefined;

fn captureAuditLine(line: []const u8) void {
    captured_audit.append(captured_allocator.dupe(u8, line) catch return) catch {};
}

test "policy gate: missing context grants no category" {
    const prev_context = active_context;
    clearContext();
    defer active_context = prev_context;
    installAuditSink(null);
    const ops = [_]Resource{
        .{ .net = .{ .host = "127.0.0.1", .port = 1234 } },
        .{ .fs = .{ .path = "fixture.txt", .write = false } },
        .{ .env = "LANG" }, .{ .run = "fixture" }, .time, .random,
    };
    for (ops) |op| try std.testing.expect(!gate(std.testing.allocator, op, 0));
    try std.testing.expect(!allowsUnconfinedHostInterop());
}

test "policy gate: native code needs explicit host authority and it does not flow to a child" {
    const allocator = std.testing.allocator;
    const policy = try parsePolicyJson(allocator,
        \\{"permissions":{"net":{"mode":"allow"},"fs":{"mode":"allow"},"env":{"mode":"allow"},"run":{"mode":"allow"},"time":{"mode":"allow"},"random":{"mode":"allow"}}}
    );
    var parent = PolicyContext.init(allocator, 10, policy);
    defer parent.deinit(allocator);
    const prev_context = active_context;
    installContext(&parent);
    defer active_context = prev_context;
    try std.testing.expect(!allowsUnconfinedHostInterop());
    parent.trusted_native = true;
    try std.testing.expect(allowsUnconfinedHostInterop());
    var child = try parent.deriveChild(allocator, 11, try parent.policy.clone(allocator));
    defer child.deinit(allocator);
    try std.testing.expect(!child.trusted_native);
    installContext(&child);
    try std.testing.expect(!allowsUnconfinedHostInterop());
    child.trusted_native = true;
    child.policy.net.mode = .deny;
    try std.testing.expect(!allowsUnconfinedHostInterop());
}

test "policy gate: denial is audited, token allows exactly once, base allow keeps token" {
    const allocator = std.testing.allocator;
    captured_audit = std.array_list.Managed([]u8).init(allocator);
    captured_allocator = allocator;
    defer {
        for (captured_audit.items) |line| allocator.free(line);
        captured_audit.deinit();
    }
    installAuditSink(captureAuditLine);
    defer installAuditSink(null);

    const policy = try parsePolicyJson(allocator, "{\"permissions\":{\"env\":{\"allow\":[\"PUBLIC\"]}}}");
    var ctx = PolicyContext.init(allocator, 9, policy);
    defer ctx.deinit(allocator);
    const prev_context = active_context;
    installContext(&ctx);
    defer active_context = prev_context;

    // Denied by policy, audited once.
    try std.testing.expect(!gate(allocator, .{ .env = "SECRET" }, 100));
    try std.testing.expectEqual(@as(usize, 1), captured_audit.items.len);
    try std.testing.expect(std.mem.indexOf(u8, captured_audit.items[0], "\"decision\":\"deny\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, captured_audit.items[0], "\"resource\":\"SECRET\"") != null);

    // Base-policy allow does not consume the token.
    try ctx.mintToken(allocator, .env, "PUBLIC", 100, default_token_ttl_ns);
    try std.testing.expect(gate(allocator, .{ .env = "PUBLIC" }, 200));
    try std.testing.expectEqual(@as(usize, 1), ctx.tokens.items.len);

    // Token covers one otherwise-denied call, then it is gone.
    try ctx.mintToken(allocator, .env, "SECRET", 100, default_token_ttl_ns);
    try std.testing.expect(gate(allocator, .{ .env = "SECRET" }, 300));
    try std.testing.expect(!gate(allocator, .{ .env = "SECRET" }, 400));
    try std.testing.expectEqual(@as(usize, 3), captured_audit.items.len);
    try std.testing.expect(std.mem.indexOf(u8, captured_audit.items[1], "\"source\":\"token\"") != null);
}
