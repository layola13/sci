"""Reviewed Linux ABI entrypoints. These exact names must have fresh receipts."""
MUTATORS = {"sa_env_set_current_dir", "sa_deno_chdir", "sa_env_set_var",
            "sa_deno_env_set", "sa_env_remove_var", "sa_deno_env_delete"}
# Whole-environment export: per-key env grants cannot confine it, so it
# takes the same unconfined-host authority as the mutators.
EXPORTERS = {"sa_env_vars_json"}
LAUNCH = {"sa_std_process_" + s for s in
          ("run", "run_cwd", "spawn", "spawn_cwd", "spawn_stream", "spawn_stream_cwd",
           "spawn_bidi", "spawn_bidi_cwd", "exec_capture", "exec_capture_cwd", "exec_command_ext")}
LAUNCH |= {"sa_std_process_" + op + "_command_ext" + kind
           for op in ("run", "spawn", "spawn_stream")
           for kind in ("", "_pidfd", "_uid_gid", "_groups", "_chroot")}
MODES = ("missing", "deny", "scoped", "managed-all", "trusted")

SATELLITE = {"sa_pty_spawn", "sa_fs_chroot"}
