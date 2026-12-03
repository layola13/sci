//! Probe the host's real sandbox enforcement state (A_lock_truthful, muse 30598).
//!
//! The permissions.lock `sandbox_enforced` field used to be a hardcoded
//! `false`: no code path could ever write `true`, so a formally installed
//! privileged plugin could never pass the runtime policy gate in
//! `runtimePolicyDenialForDirectory`. The vote (A_lock_truthful) says the
//! lock must record the host's *measured* enforcement state instead.
//!
//! What is measured here, and only this: whether the current process runs
//! under a kernel seccomp filter. `prctl(PR_GET_SECCOMP)` returns the
//! kernel-reported mode for this process: 0 = no seccomp, 1 = strict,
//! 2 = filter. A filter is process-wide and is inherited across `execve`,
//! so it also binds code the host loads later via `dlopen`, including
//! plugin `.so` files. That is the one kernel-reported fact that directly
//! states "this process's syscalls are filtered".
//!
//! What this does NOT claim: the full worker-process plus broker sandbox
//! from docs/design.md (broker-mediated fs/net/env/process, direct syscalls
//! refused by kernel policy) is still future work; this probe measures the
//! syscall-filter leg only. The lock also records the probe method
//! (`sandbox_probe=seccomp-filter` or `none`) so the record is auditable.
//! The gate trusts the lock as before: a lock written under enforcement
//! stays true if the plugin is later run unenforced. Re-probing live at
//! load time is recorded future work, not done here.

const std = @import("std");
const builtin = @import("builtin");

/// Result of probing the host enforcement state at this moment.
pub const SandboxProbe = struct {
    /// True iff a kernel seccomp filter is active on this process.
    enforced: bool,
    /// How the value was measured: "seccomp-filter" or "none".
    method: []const u8,
};

/// Measure the host enforcement state right now. Never errors: any
/// measurement failure (non-Linux target, prctl unavailable) is reported
/// as not enforced, i.e. fail closed. A live process can never observe
/// strict mode (1): it permits only read/write/_exit/sigreturn, so only
/// filter mode (2) counts as enforced.
pub fn probeSandboxEnforcement() SandboxProbe {
    if (builtin.os.tag != .linux) return .{ .enforced = false, .method = "none" };
    const mode = std.os.linux.prctl(@intFromEnum(std.os.linux.PR.GET_SECCOMP), 0, 0, 0, 0);
    if (mode != std.os.linux.SECCOMP.MODE.FILTER) return .{ .enforced = false, .method = "none" };
    return .{ .enforced = true, .method = "seccomp-filter" };
}

test "probe is deterministic and method matches the flag" {
    const first = probeSandboxEnforcement();
    const second = probeSandboxEnforcement();
    try std.testing.expectEqual(first.enforced, second.enforced);
    try std.testing.expectEqualStrings(first.method, second.method);
    if (first.enforced) {
        try std.testing.expectEqualStrings("seccomp-filter", first.method);
    } else {
        try std.testing.expectEqualStrings("none", first.method);
    }
}
