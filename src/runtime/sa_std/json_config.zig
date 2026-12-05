//! Compile-time knobs for the sa_std JSON scanner / benchmark driver.
//!
//! Both knobs are compile-time constants: flipping one requires rebuilding
//! libsa_std.a.  They are deliberately *not* runtime state so the default
//! (production) build pays nothing for instrumentation or AVX2 code.
//!
//! instrument: collect scanner counters (reset reloads, token total, strings
//!   that actually enter the SIMD string path, plus supporting counts).  The
//!   counters are printed by json_bench mode 4 ("instrument").
//! avx2: opt in to 32-byte lanes.  The 32-byte path is *only* selected when
//!   this is true AND the build target explicitly provides +avx2; otherwise
//!   the scanner stays at 16 bytes (SSE2 baseline).  The default scan mode is
//!   scalar regardless; SIMD remains a separate export (mode 3).
//! fast_dom: build std.json.Value from the structural scan instead of going
//!   through std.json.parseFromSlice.  Set false for an A/B measurement of
//!   the DOM-build contribution to parse-dom throughput.
pub const instrument: bool = false;
pub const avx2: bool = false;
pub const fast_dom: bool = true;
//! Rebuild libsa_std.a after changing any knob.
