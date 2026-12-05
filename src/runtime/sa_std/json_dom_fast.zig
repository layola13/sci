//! Fast DOM construction from the structural scan token stream.
//!
//! parse-dom previously called std.json.parseFromSlice, which tokenizes with
//! std.json.Scanner and builds the tree through a stack of std.json.Value.
//! Here the (fused, mask-based) sa_std structural scanner supplies the tokens
//! and the tree is built directly into an arena.
//!
//! Correctness policy: this module is best-effort.  ANY uncertainty -- a
//! rejected scan, a malformed escape/number, a duplicate object key, an
//! unusual nesting depth, an allocation failure -- returns null and the
//! caller falls back to the original std.json.parseFromSlice path.  Strings
//! are decoded exactly like std.json.Scanner with `.alloc_if_needed`, and
//! numbers go through std.json.Value.parseFromNumberSlice, so the resulting
//! Value tree (and therefore the benchmark checksum) matches std.json
//! byte-for-byte on every input this module accepts.
const std = @import("std");
const json_scan = @import("json.zig");

const Value = std.json.Value;
const ObjectMap = std.json.ObjectMap;
const Array = std.json.Array;
const Allocator = std.mem.Allocator;

const K_OBJECT_BEGIN = json_scan.JSON_STRUCT_KIND_OBJECT_BEGIN;
const K_OBJECT_END = json_scan.JSON_STRUCT_KIND_OBJECT_END;
const K_ARRAY_BEGIN = json_scan.JSON_STRUCT_KIND_ARRAY_BEGIN;
const K_ARRAY_END = json_scan.JSON_STRUCT_KIND_ARRAY_END;
const K_STRING = json_scan.JSON_STRUCT_KIND_STRING;
const K_NUMBER = json_scan.JSON_STRUCT_KIND_NUMBER;
const K_TRUE = json_scan.JSON_STRUCT_KIND_TRUE;
const K_FALSE = json_scan.JSON_STRUCT_KIND_FALSE;
const K_NULL = json_scan.JSON_STRUCT_KIND_NULL;
const K_COLON = json_scan.JSON_STRUCT_KIND_COLON;
const K_COMMA = json_scan.JSON_STRUCT_KIND_COMMA;
const K_END = json_scan.JSON_STRUCT_KIND_END;

inline fn tokKind(token: u64) u8 {
    return @intCast(token >> 56);
}
inline fn tokOff(token: u64) usize {
    return @intCast((token >> 28) & ((@as(u64, 1) << 28) - 1));
}
inline fn tokLen(token: u64) usize {
    return @intCast(token & ((@as(u64, 1) << 28) - 1));
}

inline fn hexDigit(c: u8) ?u16 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => null,
    };
}

fn readHex4(raw: []const u8, at: usize) ?u16 {
    if (at + 4 > raw.len) return null;
    var value: u16 = 0;
    for (raw[at..][0..4]) |c| {
        const digit = hexDigit(c) orelse return null;
        value = value * 16 + digit;
    }
    return value;
}

/// Decode one raw string body.  `null` means "let std.json decide" (the
/// caller falls back), which is how invalid UTF-8 / escapes keep identical
/// accept-reject behaviour and error semantics.
fn decodeString(allocator: Allocator, raw: []const u8) ?[]const u8 {
    if (!std.unicode.utf8ValidateSlice(raw)) return null;
    if (std.mem.indexOfScalar(u8, raw, '\\') == null) {
        // std.json.Scanner's default `.alloc_if_needed` returns a slice into
        // the input when no escape needs decoding.
        return raw;
    }
    const out = allocator.alloc(u8, raw.len) catch return null;
    var src: usize = 0;
    var dst: usize = 0;
    while (src < raw.len) {
        const c = raw[src];
        if (c < 0x20) return null; // bare control byte: std.json rejects
        if (c != '\\') {
            out[dst] = c;
            dst += 1;
            src += 1;
            continue;
        }
        if (src + 1 >= raw.len) return null;
        const esc = raw[src + 1];
        switch (esc) {
            '"', '\\', '/' => {
                out[dst] = esc;
                dst += 1;
                src += 2;
            },
            'b' => {
                out[dst] = 0x08;
                dst += 1;
                src += 2;
            },
            'f' => {
                out[dst] = 0x0c;
                dst += 1;
                src += 2;
            },
            'n' => {
                out[dst] = '\n';
                dst += 1;
                src += 2;
            },
            'r' => {
                out[dst] = '\r';
                dst += 1;
                src += 2;
            },
            't' => {
                out[dst] = '\t';
                dst += 1;
                src += 2;
            },
            'u' => {
                const cp: u16 = readHex4(raw, src + 2) orelse return null;
                src += 6;
                if (std.unicode.utf16IsHighSurrogate(cp)) {
                    if (src + 6 > raw.len or raw[src] != '\\' or raw[src + 1] != 'u') return null;
                    const low = readHex4(raw, src + 2) orelse return null;
                    if (!std.unicode.utf16IsLowSurrogate(low)) return null;
                    src += 6;
                    const pair = [_]u16{ cp, low };
                    const decoded = std.unicode.utf16DecodeSurrogatePair(&pair) catch return null;
                    const len = std.unicode.utf8Encode(decoded, out[dst..]) catch return null;
                    dst += len;
                } else if (std.unicode.utf16IsLowSurrogate(cp)) {
                    return null; // std.json rejects an unpaired low surrogate
                } else {
                    const len = std.unicode.utf8Encode(cp, out[dst..]) catch return null;
                    dst += len;
                }
            },
            else => return null,
        }
    }
    return out[0..dst];
}

/// Strict RFC 8259 number grammar, matching std.json.Scanner's states
/// (number_minus / number_leading_zero / number_int / number_frac / number_exp).
fn validJsonNumber(s: []const u8) bool {
    if (s.len == 0) return false;
    var i: usize = 0;
    if (s[0] == '-') {
        i = 1;
        if (i == s.len) return false;
    }
    if (s[i] == '0') {
        i += 1;
        if (i < s.len and s[i] >= '0' and s[i] <= '9') return false; // leading zero
    } else if (s[i] >= '1' and s[i] <= '9') {
        i += 1;
        while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) {}
    } else return false;
    if (i < s.len and s[i] == '.') {
        i += 1;
        if (i == s.len or s[i] < '0' or s[i] > '9') return false;
        while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) {}
    }
    if (i < s.len and (s[i] == 'e' or s[i] == 'E')) {
        i += 1;
        if (i < s.len and (s[i] == '+' or s[i] == '-')) i += 1;
        if (i == s.len or s[i] < '0' or s[i] > '9') return false;
        while (i < s.len and s[i] >= '0' and s[i] <= '9') : (i += 1) {}
    }
    return i == s.len;
}

const Cursor = struct {
    tokens: []const u64,
    idx: usize = 0,

    inline fn take(self: *@This()) ?u64 {
        if (self.idx >= self.tokens.len) return null;
        const token = self.tokens[self.idx];
        self.idx += 1;
        return token;
    }
};

const max_depth: usize = 256; // std.json.Scanner's default nesting limit

/// One token pre-pass to size every ObjectMap / Array exactly once.  std.json
/// grows these from zero and rehashes on the way; on object-heavy corpora that
/// is a large share of DOM-build time.  A wrong hint is harmless (it only
/// changes allocation size), so this never affects parsing decisions.
fn reserveCapacities(allocator: Allocator, tokens: []const u64) ?[]usize {
    const caps = allocator.alloc(usize, tokens.len) catch return null;
    @memset(caps, 0);
    const Frame = struct { begin: usize, count: usize };
    var stack = std.array_list.Managed(Frame).init(allocator);
    defer stack.deinit();
    for (tokens, 0..) |token, i| {
        const kind = tokKind(token);
        switch (kind) {
            K_OBJECT_BEGIN, K_ARRAY_BEGIN => {
                if (stack.items.len != 0) stack.items[stack.items.len - 1].count += 1;
                stack.append(.{ .begin = i, .count = 0 }) catch return null;
            },
            K_OBJECT_END, K_ARRAY_END => {
                const frame = stack.pop() orelse return null;
                caps[frame.begin] = frame.count;
            },
            K_COLON, K_COMMA, K_END => {},
            K_STRING => {
                // A key is a string immediately followed by ':'.
                const is_key = i + 1 < tokens.len and tokKind(tokens[i + 1]) == K_COLON;
                if (!is_key and stack.items.len != 0) stack.items[stack.items.len - 1].count += 1;
            },
            else => {
                if (stack.items.len != 0) stack.items[stack.items.len - 1].count += 1;
            },
        }
    }
    if (stack.items.len != 0) return null;
    return caps;
}

fn parseValue(allocator: Allocator, input: []const u8, caps: []const usize, cur: *Cursor, depth: usize) ?Value {
    if (depth > max_depth) return null;
    const token = cur.take() orelse return null;
    const begin = cur.idx - 1;
    const kind = tokKind(token);
    switch (kind) {
        K_OBJECT_BEGIN => {
            var object: ObjectMap = .empty;
            object.ensureTotalCapacity(allocator, caps[begin]) catch return null;
            var expect_key = true;
            var seen_any = false;
            while (true) {
                const next = cur.take() orelse return null;
                if (!expect_key) {
                    if (tokKind(next) == K_OBJECT_END) break;
                    if (tokKind(next) != K_COMMA) return null;
                    expect_key = true;
                    continue;
                }
                if (tokKind(next) == K_OBJECT_END) {
                    if (seen_any) return null; // trailing comma: std.json rejects
                    break; // empty object
                }
                if (tokKind(next) != K_STRING) return null;
                const raw_key = input[tokOff(next)..][0..tokLen(next)];
                const key = decodeString(allocator, raw_key) orelse return null;
                const colon = cur.take() orelse return null;
                if (tokKind(colon) != K_COLON) return null;
                const child = parseValue(allocator, input, caps, cur, depth + 1) orelse return null;
                const slot = object.getOrPut(allocator, key) catch return null;
                if (slot.found_existing) return null; // duplicate field: std.json errors
                slot.value_ptr.* = child;
                expect_key = false;
                seen_any = true;
            }
            return Value{ .object = object };
        },
        K_ARRAY_BEGIN => {
            var array = Array.init(allocator);
            array.ensureTotalCapacity(caps[begin]) catch return null;
            var expect_value = true;
            while (true) {
                const next = cur.take() orelse return null;
                if (!expect_value) {
                    if (tokKind(next) == K_ARRAY_END) break;
                    if (tokKind(next) != K_COMMA) return null;
                    expect_value = true;
                    continue;
                }
                if (tokKind(next) == K_ARRAY_END) {
                    if (array.items.len != 0) return null;
                    break; // empty array
                }
                cur.idx -= 1; // parseValue consumes the first token itself
                const child = parseValue(allocator, input, caps, cur, depth + 1) orelse return null;
                array.append(child) catch return null;
                expect_value = false;
            }
            return Value{ .array = array };
        },
        K_STRING => {
            const raw = input[tokOff(token)..][0..tokLen(token)];
            return Value{ .string = decodeString(allocator, raw) orelse return null };
        },
        K_NUMBER => {
            const raw = input[tokOff(token)..][0..tokLen(token)];
            if (!validJsonNumber(raw)) return null;
            return Value.parseFromNumberSlice(raw);
        },
        K_TRUE => return Value{ .bool = true },
        K_FALSE => return Value{ .bool = false },
        K_NULL => return Value{ .null = {} },
        else => return null,
    }
}

/// Build a Value tree from the structural scan.  Returns null on any doubt;
/// the caller must then use std.json.parseFromSlice unchanged.
pub fn tryParseValue(allocator: Allocator, input: []const u8) ?Value {
    if (input.len == 0) return null;
    const tokens = std.heap.page_allocator.alloc(u64, input.len + 1) catch return null;
    defer std.heap.page_allocator.free(tokens);
    // Default (scalar) scan keeps parse-dom independent of the optional SIMD
    // path; the token stream is byte-identical by the differential test.
    const n = json_scan.sa_json_scan_scalar(input.ptr, input.len, tokens.ptr, tokens.len);
    if (n <= 0) return null;
    const token_slice = tokens[0..@intCast(n)];
    const caps = reserveCapacities(std.heap.page_allocator, token_slice) orelse return null;
    defer std.heap.page_allocator.free(caps);
    var cur = Cursor{ .tokens = token_slice };
    const value = parseValue(allocator, input, caps, &cur, 0) orelse return null;
    const last = cur.take() orelse return null;
    if (tokKind(last) != K_END or cur.idx != token_slice.len) return null;
    return value;
}



test "fast DOM tree matches std.json exactly (stringified) on representative inputs" {
    const cases = [_][]const u8{
        "{}",
        "[]",
        " {\"a\":1,\"b\":[true,false,null,-1.5e+3,2]} ",
        "{\"esc\":\"a\\\"b\\\\c\\n\\u00e9\",\"utf8\":\"\xe4\xbd\xa0\xe5\xa5\xbd\xf0\x9f\x98\x80\"}",
        "{\"pair\":\"\\ud83d\\ude00\"}",
        "-0",
        "9223372036854775808",
        "[1.0,2e-3,0,-0.5]",
        "{\"dup\":1,\"dup\":2}",
        "{\"a\":1,}",
        "[1,]",
        "{\"a\":1",
        "tru",
        "\"a\\q\"",
        "\"\\ud800\"",
    };
    for (cases) |input| {
        const expected = std.json.parseFromSlice(Value, std.testing.allocator, input, .{});
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const fast_value = tryParseValue(arena.allocator(), input);
        if (expected) |doc| {
            defer doc.deinit();
            const actual = fast_value orelse return error.FastDomRejectedValidInput;
            const a = try std.json.Stringify.valueAlloc(std.testing.allocator, doc.value, .{});
            defer std.testing.allocator.free(a);
            const b = try std.json.Stringify.valueAlloc(std.testing.allocator, actual, .{});
            defer std.testing.allocator.free(b);
            try std.testing.expectEqualStrings(a, b);
        } else |_| {
            try std.testing.expect(fast_value == null);
        }
    }
}
