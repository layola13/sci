//! Linux/wasm face of the shared host-policy bootstrap
//! (../policy_bootstrap.zig). The implementation lives there so the
//! Windows runtime enforces identical semantics; this file only adds
//! the ELF .init_array constructor entry that installs the policy
//! before main on Linux.

const bootstrap = @import("../policy_bootstrap.zig");

pub const policyBootstrapWriteStderr = bootstrap.policyBootstrapWriteStderr;
pub const policyAuditSink = bootstrap.policyAuditSink;
pub const policyBootstrapFail = bootstrap.policyBootstrapFail;
pub const policyEnvFlag = bootstrap.policyEnvFlag;
pub const installPolicyText = bootstrap.installPolicyText;
pub const applySigpipeIgnore = bootstrap.applySigpipeIgnore;
pub const installSigpipeIgnore = bootstrap.installSigpipeIgnore;
pub const sa_install_sigpipe_ignore = bootstrap.sa_install_sigpipe_ignore;
pub const policyBootstrap = bootstrap.policyBootstrap;

// align(8) is load-bearing: with a larger section alignment the linker
// pads .init_array up to the boundary, and glibc's init walk calls that
// zero padding as a null function pointer before main ever runs.
pub var policy_bootstrap_init_entry: *const fn () callconv(.c) void align(8) linksection(".init_array") = &bootstrap.policyBootstrap;
