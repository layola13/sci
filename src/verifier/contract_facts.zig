// contract-sa-facts (muse 56075): SA minimal fact registry + checker-stamped
// facts. Spec: CONTRACT-CORPUS-135 (CB135) 1A static closure, requirement v1
// P0 = fact issuance/invalidation binding.
//
// Model (CB135 section 1.3 three elements):
//  1. Fact issuance/invalidation: every fact is issued by the checker at a
//     site, bound to the subject variable's generation. Assignment/mutation
//     invalidates the subject (generation bump + state flip with site);
//     an invalidated fact can never discharge again (PSA-E2108 class).
//     Re-issue after invalidation binds to the new generation.
//  2. Fixed-width exit semantics: a registry has one width (i32 or i64).
//     Constants outside the width are rejected (PSA-E2111), never
//     truncated; facts of another width are rejected (PSA-E2102).
//     Wrapped-add issuance applies two's-complement wrap at the width.
//  3. Interval add/difference constraints: comparisons are difference
//     constraints x - y <= c; discharge is shortest-path entailment, so
//     dominance chains (a<=b, b<=c |- a<=c) and strictness are exact.
//
// Checker stamp: issuance/invalidation require a CheckerStamp. The stamp
// constructor is re-exported only through verifier.zig (the checker);
// a forged/zero stamp is rejected. This is an API boundary, not a
// cryptographic one: code that imports this file directly can mint a
// stamp, so the registry must only be driven by checker code paths.
//
// Strict subset boundary (contract-strict-56892, muse 56884/56892).
// Inside: single width (i32/i64 per registry), conjunctive atomic
// difference comparisons lt/le/gt/ge/eq, well-formed terms (var xor
// const, non-empty subject name), at least one subject per comparison,
// at most max_subjects (63) distinct subjects per registry (graph node
// budget: 64 nodes incl. ZERO). Outside -> error.OutsideSubset, loud
// rejection, never silent acceptance/dropping: ne comparisons,
// const-const comparisons, malformed var+const terms, empty subject
// names, subject overflow. Contradictory facts are precondition-
// unsatisfiable (PSA-E2100), not postcondition-unproven.
//
// Diagnostic classes (CB135 provisional PSA-E21xx) map to errors:
//  OutsideSubset         -> PSA-E2103 contract-non-conjunctive
//  FactInvalidated       -> PSA-E2108 contract-fact-invalidated
//  WidthMismatch         -> PSA-E2102 contract-width-mismatch
//  ConstantBound         -> PSA-E2111 contract-constant-bound
//  PostconditionUnproven -> PSA-E2101 contract-postcondition-unproven
//  PreconditionUnproven  -> PSA-E2100 contract-precondition-unproven
//  BadStamp              -> (no class; internal misuse)

const std = @import("std");

pub const Width = enum {
    i32,
    i64,

    pub fn min(self: Width) i128 {
        return switch (self) {
            .i32 => -2147483648,
            .i64 => -9223372036854775808,
        };
    }
    pub fn max(self: Width) i128 {
        return switch (self) {
            .i32 => 2147483647,
            .i64 => 9223372036854775807,
        };
    }
    pub fn fits(self: Width, value: i128) bool {
        return value >= self.min() and value <= self.max();
    }
    pub fn wrap(self: Width, value: i128) i128 {
        const bits: u7 = switch (self) {
            .i32 => 32,
            .i64 => 64,
        };
        const modulus: i128 = @as(i128, 1) << bits;
        var r = @mod(value - self.min(), modulus);
        if (r < 0) r += modulus;
        return r + self.min();
    }
};

pub const Op = enum { lt, le, gt, ge, eq, ne };

pub const Term = struct {
    var_name: ?[]const u8 = null,
    const_value: i128 = 0,

    pub fn isVar(self: Term) bool {
        return self.var_name != null;
    }
};

pub const Comparison = struct {
    lhs: Term,
    op: Op,
    rhs: Term,
};

/// Distinct-subject budget per registry (graph nodes: ZERO + subjects).
pub const max_subjects = 63;

fn checkStrictTerm(term: Term) Error!void {
    if (term.var_name) |name| {
        if (name.len == 0) return error.OutsideSubset;
        if (term.const_value != 0) return error.OutsideSubset; // var+const
    }
}

/// Strict-subset shape check (stateless part): op in lt/le/gt/ge/eq,
/// well-formed terms, at least one subject. Subject-count capacity is
/// enforced by Registry.issue. Outside -> error.OutsideSubset (E2103).
pub fn checkStrictSubset(cmp: Comparison) Error!void {
    if (cmp.op == .ne) return error.OutsideSubset;
    try checkStrictTerm(cmp.lhs);
    try checkStrictTerm(cmp.rhs);
    if (!cmp.lhs.isVar() and !cmp.rhs.isVar()) return error.OutsideSubset;
}

const stamp_magic: u64 = 0x5341_4641_4354_0001; // "SAFACT" v1

pub const CheckerStamp = struct {
    magic: u64 = 0,
};

/// Checker-only: mint the stamp that authorizes fact issuance/invalidation.
/// Re-exported through verifier.zig; do not call from non-checker code.
pub fn checkerStamp() CheckerStamp {
    return .{ .magic = stamp_magic };
}

pub const FactId = u32;

pub const FactState = enum { issued, invalidated };

pub const Fact = struct {
    id: FactId,
    cmp: Comparison,
    width: Width,
    issue_site: []const u8,
    invalidate_site: ?[]const u8 = null,
    state: FactState = .issued,
    // Generation of each named subject at issuance; a fact is live only
    // while every subject generation still matches the registry's.
    lhs_generation: u32 = 0,
    rhs_generation: u32 = 0,
};

pub const Error = error{
    OutsideSubset,
    BadStamp,
    WidthMismatch,
    ConstantBound,
    FactInvalidated,
    PostconditionUnproven,
    PreconditionUnproven,
    UnknownFact,
    OutOfMemory,
};

const max_vars = 64;
const inf: i128 = @as(i128, 1) << 100;

pub const Registry = struct {
    allocator: std.mem.Allocator,
    width: Width,
    facts: std.ArrayList(Fact) = .empty,
    generations: std.StringHashMap(u32),
    subjects: std.StringHashMap(void),
    next_id: FactId = 1,

    pub fn init(allocator: std.mem.Allocator, width: Width) Registry {
        return .{
            .allocator = allocator,
            .width = width,
            .generations = std.StringHashMap(u32).init(allocator),
            .subjects = std.StringHashMap(void).init(allocator),
        };
    }

    pub fn deinit(self: *Registry) void {
        self.facts.deinit(self.allocator);
        self.generations.deinit();
        self.subjects.deinit();
    }

    fn checkStamp(stamp: CheckerStamp) Error!void {
        if (stamp.magic != stamp_magic) return error.BadStamp;
    }

    fn generationOf(self: *Registry, name: []const u8) u32 {
        return self.generations.get(name) orelse 0;
    }

    fn checkTerm(self: *Registry, term: Term) Error!void {
        if (!term.isVar() and !self.width.fits(term.const_value))
            return error.ConstantBound;
    }

    /// Issue a checker-stamped fact at `site`. The fact is bound to the
    /// current generation of every variable it mentions.
    pub fn issue(self: *Registry, stamp: CheckerStamp, cmp: Comparison, site: []const u8) Error!FactId {
        return self.issueWidth(stamp, self.width, cmp, site);
    }

    pub fn issueWidth(self: *Registry, stamp: CheckerStamp, width: Width, cmp: Comparison, site: []const u8) Error!FactId {
        try checkStamp(stamp);
        if (width != self.width) return error.WidthMismatch;
        try checkStrictSubset(cmp);
        try self.checkTerm(cmp.lhs);
        try self.checkTerm(cmp.rhs);
        // Subject capacity: reject whole comparison, register nothing,
        // when its new subjects would exceed the graph node budget.
        var new_subjects: usize = 0;
        if (cmp.lhs.var_name) |n| {
            if (!self.subjects.contains(n)) new_subjects += 1;
        }
        if (cmp.rhs.var_name) |n| {
            const dup = cmp.lhs.var_name != null and std.mem.eql(u8, cmp.lhs.var_name.?, n);
            if (!dup and !self.subjects.contains(n)) new_subjects += 1;
        }
        if (self.subjects.count() + new_subjects > max_subjects)
            return error.OutsideSubset;
        if (cmp.lhs.var_name) |n| try self.subjects.put(n, {});
        if (cmp.rhs.var_name) |n| try self.subjects.put(n, {});
        const id = self.next_id;
        self.next_id += 1;
        try self.facts.append(self.allocator, .{
            .id = id,
            .cmp = cmp,
            .width = width,
            .issue_site = site,
            .lhs_generation = if (cmp.lhs.var_name) |n| self.generationOf(n) else 0,
            .rhs_generation = if (cmp.rhs.var_name) |n| self.generationOf(n) else 0,
        });
        return id;
    }

    /// Invalidate every live fact mentioning `name` (assignment/mutation of
    /// the subject). Bumps the subject generation so stale facts stay dead
    /// even if the same comparison is later re-issued.
    pub fn invalidateSubject(self: *Registry, stamp: CheckerStamp, name: []const u8, site: []const u8) Error!void {
        try checkStamp(stamp);
        const gen = self.generationOf(name) + 1;
        try self.generations.put(name, gen);
        for (self.facts.items) |*fact| {
            if (fact.state != .issued) continue;
            const mentions = (fact.cmp.lhs.var_name != null and std.mem.eql(u8, fact.cmp.lhs.var_name.?, name)) or
                (fact.cmp.rhs.var_name != null and std.mem.eql(u8, fact.cmp.rhs.var_name.?, name));
            if (mentions) {
                fact.state = .invalidated;
                fact.invalidate_site = site;
            }
        }
    }

    pub fn invalidateFact(self: *Registry, stamp: CheckerStamp, id: FactId, site: []const u8) Error!void {
        try checkStamp(stamp);
        for (self.facts.items) |*fact| {
            if (fact.id == id) {
                if (fact.state == .issued) {
                    fact.state = .invalidated;
                    fact.invalidate_site = site;
                }
                return;
            }
        }
        return error.UnknownFact;
    }

    fn isLive(self: *Registry, fact: *const Fact) bool {
        if (fact.state != .issued) return false;
        if (fact.cmp.lhs.var_name) |n| {
            if (self.generationOf(n) != fact.lhs_generation) return false;
        }
        if (fact.cmp.rhs.var_name) |n| {
            if (self.generationOf(n) != fact.rhs_generation) return false;
        }
        return true;
    }

    pub const WrappedAddResult = struct {
        fact_id: ?FactId = null,
        /// The addition definitely wrapped at the registry width.
        wrapped: bool = false,
        /// Wrap cannot be ruled out from live facts; no equality issued.
        wrap_possible: bool = false,
    };

    /// Issue `dst == wrap(src + delta)` when src's exact value is known
    /// from live facts. If wrap is possible but not certain, issue nothing
    /// and report wrap_possible (caller must not assume dst > src).
    /// Invalidates dst's prior facts first (assignment semantics).
    pub fn issueWrappedAdd(self: *Registry, stamp: CheckerStamp, dst: []const u8, src: []const u8, delta: i128, site: []const u8) Error!WrappedAddResult {
        try checkStamp(stamp);
        if (!self.width.fits(delta)) return error.ConstantBound;
        // Exact src value from live equality facts, if any.
        var exact: ?i128 = null;
        for (self.facts.items) |*fact| {
            if (!self.isLive(fact)) continue;
            if (fact.cmp.op != .eq) continue;
            if (fact.cmp.lhs.var_name != null and std.mem.eql(u8, fact.cmp.lhs.var_name.?, src) and !fact.cmp.rhs.isVar())
                exact = fact.cmp.rhs.const_value;
            if (fact.cmp.rhs.var_name != null and std.mem.eql(u8, fact.cmp.rhs.var_name.?, src) and !fact.cmp.lhs.isVar())
                exact = fact.cmp.lhs.const_value;
        }
        // Bounds for wrap possibility: src upper bound from live facts.
        var src_hi: i128 = self.width.max();
        var src_lo: i128 = self.width.min();
        if (self.boundOf(src, true)) |hi| src_hi = hi;
        if (self.boundOf(src, false)) |lo| src_lo = lo;

        try self.invalidateSubject(stamp, dst, site);
        if (exact) |value| {
            const raw = value + delta;
            const wrapped_value = self.width.wrap(raw);
            const id = try self.issue(stamp, .{
                .lhs = .{ .var_name = dst },
                .op = .eq,
                .rhs = .{ .const_value = wrapped_value },
            }, site);
            return .{ .fact_id = id, .wrapped = wrapped_value != raw, .wrap_possible = wrapped_value != raw };
        }
        const wrap_possible = (delta > 0 and src_hi > self.width.max() - delta) or
            (delta < 0 and src_lo < self.width.min() - delta);
        if (!wrap_possible) {
            // No wrap. dst == src + delta with delta != 0 needs const-shifted
            // terms, which the minimal registry does not represent; only the
            // delta == 0 equality is issued. Callers get wrap_possible=false
            // and may issue their own bounds.
            if (delta == 0) {
                const id = try self.issue(stamp, .{
                    .lhs = .{ .var_name = dst },
                    .op = .eq,
                    .rhs = .{ .var_name = src },
                }, site);
                return .{ .fact_id = id };
            }
            return .{ .wrap_possible = false };
        }
        return .{ .wrap_possible = true };
    }

    fn boundOf(self: *Registry, name: []const u8, upper: bool) ?i128 {
        var best: ?i128 = null;
        for (self.facts.items) |*fact| {
            if (!self.isLive(fact)) continue;
            const c = fact.cmp;
            if (upper) {
                // name <= k / name < k
                if (c.lhs.var_name != null and std.mem.eql(u8, c.lhs.var_name.?, name) and !c.rhs.isVar()) {
                    const cand: ?i128 = switch (c.op) {
                        .le, .eq => c.rhs.const_value,
                        .lt => c.rhs.const_value - 1,
                        else => null,
                    };
                    if (cand) |value| best = if (best) |b| @min(b, value) else value;
                }
                if (c.rhs.var_name != null and std.mem.eql(u8, c.rhs.var_name.?, name) and !c.lhs.isVar()) {
                    const cand: ?i128 = switch (c.op) {
                        .ge, .eq => c.lhs.const_value,
                        .gt => c.lhs.const_value - 1,
                        else => null,
                    };
                    if (cand) |value| best = if (best) |b| @min(b, value) else value;
                }
            } else {
                if (c.lhs.var_name != null and std.mem.eql(u8, c.lhs.var_name.?, name) and !c.rhs.isVar()) {
                    const cand: ?i128 = switch (c.op) {
                        .ge, .eq => c.rhs.const_value,
                        .gt => c.rhs.const_value + 1,
                        else => null,
                    };
                    if (cand) |value| best = if (best) |b| @max(b, value) else value;
                }
                if (c.rhs.var_name != null and std.mem.eql(u8, c.rhs.var_name.?, name) and !c.lhs.isVar()) {
                    const cand: ?i128 = switch (c.op) {
                        .le, .eq => c.lhs.const_value,
                        .lt => c.lhs.const_value + 1,
                        else => null,
                    };
                    if (cand) |value| best = if (best) |b| @max(b, value) else value;
                }
            }
        }
        return best;
    }

    // Difference-constraint graph over live facts. Node 0 = ZERO constant;
    // variables get nodes 1.. . Edge y -> x weight c means x - y <= c.
    const Graph = struct {
        names: [max_vars][]const u8 = undefined,
        count: usize = 1, // node 0 = ZERO
        dist: [max_vars][max_vars]i128 = undefined,

        fn nodeOf(self: *Graph, name: []const u8) ?usize {
            for (self.names[1..self.count], 1..) |n, i| {
                if (std.mem.eql(u8, n, name)) return i;
            }
            if (self.count >= max_vars) return null;
            self.names[self.count] = name;
            self.count += 1;
            return self.count - 1;
        }
        fn termNode(self: *Graph, term: Term) ?struct { node: usize, offset: i128 } {
            if (term.var_name) |n| {
                const node = self.nodeOf(n) orelse return null;
                return .{ .node = node, .offset = 0 };
            }
            return .{ .node = 0, .offset = term.const_value };
        }
    };

    fn buildGraph(self: *Registry) Graph {
        var g = Graph{};
        for (&g.dist) |*row| {
            for (row) |*cell| cell.* = inf;
        }
        for (0..max_vars) |i| g.dist[i][i] = 0;
        // Register all variables first so node indices are stable.
        for (self.facts.items) |*fact| {
            if (!self.isLive(fact)) continue;
            if (fact.cmp.lhs.var_name) |n| _ = g.nodeOf(n);
            if (fact.cmp.rhs.var_name) |n| _ = g.nodeOf(n);
        }
        for (self.facts.items) |*fact| {
            if (!self.isLive(fact)) continue;
            addComparisonEdges(&g, fact.cmp);
        }
        // Floyd-Warshall over registered nodes.
        const n = g.count;
        for (0..n) |mid| {
            for (0..n) |i| {
                if (g.dist[i][mid] == inf) continue;
                for (0..n) |j| {
                    if (g.dist[mid][j] == inf) continue;
                    const cand = g.dist[i][mid] + g.dist[mid][j];
                    if (cand < g.dist[i][j]) g.dist[i][j] = cand;
                }
            }
        }
        return g;
    }

    fn addEdge(g: *Graph, from: usize, to: usize, weight: i128) void {
        if (weight < g.dist[from][to]) g.dist[from][to] = weight;
    }

    // cmp: (x + ox) op (y + oy). Difference forms:
    //  x - y <= oy - ox        (le),  x - y <= oy - ox - 1 (lt)
    //  y - x <= ox - oy        (ge),  y - x <= ox - oy - 1 (gt)
    fn addComparisonEdges(g: *Graph, cmp: Comparison) void {
        if (cmp.op == .ne) return; // not a difference constraint
        const l = g.termNode(cmp.lhs) orelse return;
        const r = g.termNode(cmp.rhs) orelse return;
        switch (cmp.op) {
            .le => addEdge(g, r.node, l.node, r.offset - l.offset),
            .lt => addEdge(g, r.node, l.node, r.offset - l.offset - 1),
            .ge => addEdge(g, l.node, r.node, l.offset - r.offset),
            .gt => addEdge(g, l.node, r.node, l.offset - r.offset - 1),
            .eq => {
                addEdge(g, r.node, l.node, r.offset - l.offset);
                addEdge(g, l.node, r.node, l.offset - r.offset);
            },
            .ne => unreachable,
        }
    }

    pub fn isContradictory(self: *Registry) bool {
        const g = self.buildGraph();
        for (0..g.count) |i| {
            if (g.dist[i][i] < 0) return true;
        }
        return false;
    }

    fn dischargeInGraph(g: *Graph, cmp: Comparison) bool {
        if (cmp.op == .ne) return false;
        const l = g.termNode(cmp.lhs) orelse return false;
        const r = g.termNode(cmp.rhs) orelse return false;
        // Query forms as x - y <= c (or the mirrored y - x <= c).
        return switch (cmp.op) {
            .le => g.dist[r.node][l.node] <= r.offset - l.offset,
            .lt => g.dist[r.node][l.node] <= r.offset - l.offset - 1,
            .ge => g.dist[l.node][r.node] <= l.offset - r.offset,
            .gt => g.dist[l.node][r.node] <= l.offset - r.offset - 1,
            .eq => g.dist[r.node][l.node] <= r.offset - l.offset and
                g.dist[l.node][r.node] <= l.offset - r.offset,
            .ne => unreachable,
        };
    }

    /// Can live (issued, not invalidated, generation-current) facts prove
    /// `cmp`? Invalidated facts never contribute.
    pub fn discharge(self: *Registry, cmp: Comparison) Error!bool {
        try checkStrictSubset(cmp);
        try self.checkTerm(cmp.lhs);
        try self.checkTerm(cmp.rhs);
        var g = self.buildGraph();
        // Register query variables (unknown vars simply have no edges).
        if (cmp.lhs.var_name) |n| _ = g.nodeOf(n);
        if (cmp.rhs.var_name) |n| _ = g.nodeOf(n);
        return dischargeInGraph(&g, cmp);
    }

    /// Discharge citing a specific fact: citing an invalidated fact is the
    /// PSA-E2108 error, even if other facts could prove the query.
    pub fn dischargeById(self: *Registry, id: FactId, cmp: Comparison) Error!bool {
        for (self.facts.items) |*fact| {
            if (fact.id == id) {
                if (!self.isLive(fact)) return error.FactInvalidated;
                return self.discharge(cmp);
            }
        }
        return error.UnknownFact;
    }

    /// Strict discharge for ensures-style queries: distinguishes using an
    /// invalidated fact (E2108) and contradictory requires (E2100) from a
    /// merely unproven postcondition (E2101).
    pub fn require(self: *Registry, cmp: Comparison) Error!void {
        try checkStrictSubset(cmp);
        if (self.isContradictory()) return error.PreconditionUnproven;
        if (try self.discharge(cmp)) return;
        // Would an invalidated fact have proved it? Then the caller is
        // relying on a dead fact: E2108, not a plain unproven.
        for (self.facts.items) |*fact| {
            if (self.isLive(fact)) continue;
            if (sameComparison(fact.cmp, cmp)) return error.FactInvalidated;
        }
        return error.PostconditionUnproven;
    }

    fn sameTerm(a: Term, b: Term) bool {
        if (a.var_name != null and b.var_name != null)
            return std.mem.eql(u8, a.var_name.?, b.var_name.?);
        if (a.var_name == null and b.var_name == null)
            return a.const_value == b.const_value;
        return false;
    }
    fn sameComparison(a: Comparison, b: Comparison) bool {
        return a.op == b.op and sameTerm(a.lhs, b.lhs) and sameTerm(a.rhs, b.rhs);
    }
};
