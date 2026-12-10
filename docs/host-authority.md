# Host authority checkpoints

## RT-01: context establishment and native dynamic loading

Gated operations do not acquire authority from an absent policy. This applies
to the shared native policy gate, its interpreter caller, and the generated
JavaScript policy gate. Starting a program remains possible without a
policy; calling an operation that actually uses one of these gates denies.
This is **not** a claim that every runtime entrypoint already uses a gate.

An existing trusted Linux host can deliberately launch a fully unconfined
process with `SA_POLICY_ALLOW_ALL=1`. Set this in the trusted launcher before
guest code runs, not inside a guest, and do not populate it in a general
service environment. Supplying it along with a scoped policy is an error.
Normal policy JSON, even if all categories allow, does not implicitly authorize
unconfined in-process native code. The Linux `sa_dl_open` and `sa_dl_sym`
interfaces require a host-attested fully unconfined context. This permission
is not inherited by derived contexts or granted by tokens. Closing a handle
is cleanup and does not confer execution authority. Ordinary managed callers
should supply their required narrowly scoped permissions, not this trust flag.
A loaded native library is not constrained by the managed categories; this
policy is not a replacement for OS isolation or revocation of native pointers.

### Scope and reproduction of positive acceptance

* `python3 tools/policy/surface_count.py`: 127 filesystem, 226 network and
  4 dynamic-library names outside the distinct Windows runtime; separately
  117, 202 and 4 in Windows runtime sources. Counts are unique names from
  public Zig function declarations matching the prefixes in the script,
  including helpers/stubs/aliases by name; they are **not coverage**. Native
  satellite interfaces with other naming, generated code, assembly/FFI,
  prebuilt artifacts and separate Windows implementations require separate
  integration before signing off the host boundary.
* `zig test src/runtime/sa_policy.zig -lc` checks null contexts, narrowing,
  token semantics, audit decisions and explicit native authority.
* `python3 tools/policy/js-gate.py` executes the emitted policy chunk in Node
  with isolated missing, scoped, trusted and conflicting configurations.
* Build the Linux static runtime, then run
  `tools/policy/normal-authorization.sh /absolute/libsa_std.a /absolute/icu-libdir /work/directory`.
  Its ordinary, disposable file and harmless test library verify return codes
  and cleared output handles for missing, denied and managed callers; real
  file reads and the explicitly trusted library call succeed. Conflicting
  trusted/scoped startup is rejected. The C header exposes the existing
  numeric policy-denial status. No operator resources are used.

The process-global context's multi-principal concurrency, complete per-entrypoint
coverage, path-object binding, and independent backends remain separate work.
