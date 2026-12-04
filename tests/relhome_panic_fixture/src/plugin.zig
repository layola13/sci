// Minimal plugin artifact for the relhome regression matrix (DEF-RELHOME-PANIC).
// The install path only needs a buildable artifact; no descriptor, interface
// (.sai) or asset is required at install time, so this file stays empty on
// purpose: it proves the install lands under a relative HOME without panic.
pub fn relhome_minim_noop() void {}
