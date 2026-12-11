//! Shared test fixture: install a permissive policy for functional tests.
//!
//! Host-authority gates (RT-01) deny gated operations when no policy
//! context is installed. Functional tests that exercise gated entrypoints
//! (TLS/HTTP connect, HTTP listen, resolve, cert file reads) must supply
//! the context they need instead of relying on no context -- the same
//! pattern as NetGateFixture in sa_std/tests_net.zig (net-gate A).
//! Install net=allow + fs=allow for the enclosing test; deinit restores
//! the previously active context (or clears it) so neighbouring tests
//! are unaffected.
//!
//! Lifetime: create() only builds the context; install() must be called
//! on the caller's own variable (NOT inside create) so the pointer
//! handed to installContext stays live for the whole test. Installing
//! inside create and returning by value would leave active_context
//! dangling at the dead constructor frame (decide() then panics on a
//! corrupt mode -- seen 2026-12-12, 20 crashes).
const std = @import("std");
const sa_policy = @import("sa_policy.zig");

pub const TestPolicy = struct {
    ctx: sa_policy.PolicyContext,
    prev: ?*sa_policy.PolicyContext = null,
    installed: bool = false,
    finished: bool = false,

    pub fn installAllowNetFs() !TestPolicy {
        const text = "{\"permissions\":{\"net\":{\"mode\":\"allow\"},\"fs\":{\"mode\":\"allow\"}}}";
        const policy = try sa_policy.parsePolicyJson(std.testing.allocator, text);
        return TestPolicy{
            .ctx = sa_policy.PolicyContext.init(std.testing.allocator, 48081, policy),
        };
    }

    pub fn install(self: *TestPolicy) void {
        self.prev = sa_policy.active_context;
        sa_policy.installContext(&self.ctx);
        self.installed = true;
    }

    pub fn deinit(self: *TestPolicy) void {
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
