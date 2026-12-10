//! Exact, conservative 64-bit unsigned division by a known nonzero integer.
//! Other cases remain on the existing hardware division path.

const std = @import("std");

pub const Plan = union(enum) {
    shift: u6,
    high_product: struct { pre: u6, multiplier: u64, post: u6 },

    fn quotient(self: Plan, x: u64) u64 {
        return switch (self) {
            .shift => |n| x >> n,
            .high_product => |p| @as(u64, @intCast((@as(u128, x >> p.pre) * p.multiplier) >> 64)) >> p.post,
        };
    }
};

// floor(x/D) = floor((x >> pre)/d), D = d * 2^pre.
// Choose p=64+floor(log2(d)), M=ceil(2^p/d), e=M*d-2^p.
// For y=x>>pre, if e <= 2^(p-64+pre), then y*e < 2^p.
// Hence y*M/2^p differs from y/d by strictly less than 1/d,
// and cannot increase its floor, even when y mod d == d-1.
fn reciprocal(d: u64, pre: u6) ?Plan {
    const s: u6 = @intCast(63 - @clz(d));
    const exponent = @as(u7, 64) + s;
    const scale = @as(u128, 1) << exponent;
    const m = (scale + d - 1) / d;
    const e = m * d - scale;
    const bound = @as(u128, 1) << (@as(u7, s) + pre);
    if (e > bound or m > std.math.maxInt(u64)) return null;
    return .{ .high_product = .{ .pre = pre, .multiplier = @intCast(m), .post = s } };
}

pub fn forDivisor(d: u64) ?Plan {
    if (d == 0) return null;
    const zeros: u6 = @intCast(@ctz(d));
    const odd = d >> zeros;
    if (odd == 1) return .{ .shift = zeros };
    if (reciprocal(d, 0)) |p| return p;
    if (zeros == 0) return null;
    return reciprocal(odd, zeros);
}

test "unsigned divisor proof covers full-width endpoints, quotient boundaries and nominal dense inputs" {
    const expect = std.testing.expect;
    try expect(forDivisor(0) == null);
    try expect(forDivisor(7) == null); // No proof here, never approximate.
    try expect(forDivisor(25) == null); // Full-width odd case falls back even though 100 can pre-shift.
    try expect(forDivisor(10).?.high_product.pre == 0);
    try expect(forDivisor(100).?.high_product.pre == 2);
    try expect(forDivisor(1000).?.high_product.pre == 3);
    for ([_]u64{ 1, 2, 3, 5, 10, 12, 14, 100, 1000, 8192, 1 << 63 }) |d| {
        const p = forDivisor(d).?;
        for (0..65536) |small| {
            const x: u64 = @intCast(small);
            try std.testing.expectEqual(x / d, p.quotient(x));
        }
        const max = std.math.maxInt(u64);
        var x: u64 = 2701;
        for (0..4096) |_| {
            x = x *% 6364136223846793005 +% 1442695040888963407;
            const b = x / d * d;
            for ([_]u64{ b -% 1, b, b +% 1, x, max - x, max, 1 << 63 }) |v| {
                const q = p.quotient(v);
                try std.testing.expectEqual(v / d, q);
                try std.testing.expectEqual(v % d, v - q * d);
            }
        }
    }
}
