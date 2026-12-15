/* muse 55704 env-inheritance / spawn cwd / chroot gate probe (native).
   One process per policy mode; mode name in argv[1], work dir argv[2].
   Expected semantics (codified in core_misc3 saStdPolicyAllowsRun +
   tools/policy/ambient-abi.py): launch requires trusted host interop
   (ALLOW_ALL) plus run gate; env reads are per-key gated. */
#define _GNU_SOURCE
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "sa_std.h"
#ifndef SA_STD_ERR_PERMISSION_DENIED
#define SA_STD_ERR_PERMISSION_DENIED 10
#endif
#define U(s) ((const uint8_t *)(s))
static int fails = 0, total = 0;
static void check(const char *name, int cond) {
    total++;
    if (cond) printf("PASS %s\n", name);
    else { printf("FAIL %s\n", name); fails++; }
}
static char note[4096], subdir[4096], script[8192];
static int note_exists(void) { return access(note, F_OK) == 0; }
static int note_has(const char *a, const char *b) {
    FILE *f = fopen(note, "r"); if (!f) return 0;
    char buf[8192]; size_t n = fread(buf, 1, sizeof(buf) - 1, f); fclose(f);
    buf[n] = 0; return strstr(buf, a) && strstr(buf, b);
}
int main(int argc, char **argv) {
    if (argc != 3) return 71;
    const char *mode = argv[1];
    const char *work = argv[2];
    snprintf(note, sizeof(note), "%s/note.txt", work);
    snprintf(subdir, sizeof(subdir), "%s/subdir", work);
    snprintf(script, sizeof(script),
             "printf '%%s|%%s' \"$PROBE_SECRET\" \"$PWD\" > %s", note);

    int trusted = !strcmp(mode, "allow-all");
    /* env gate allows PROBE_KEY */
    int env_key = trusted || !strcmp(mode, "env-allow") || !strcmp(mode, "env-audit")
        || !strcmp(mode, "env-list-a") || !strcmp(mode, "env-list-b")
        || !strcmp(mode, "managed-all");
    /* env gate allows HOME/TMPDIR/XDG_DATA_HOME */
    int env_derived = trusted || !strcmp(mode, "env-allow") || !strcmp(mode, "env-audit")
        || !strcmp(mode, "env-list-b") || !strcmp(mode, "managed-all");

    uint64_t h;
    h = sa_env_get(U("PROBE_KEY"), 9);
    check("env_get_key", env_key ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    check("env_has_key", sa_env_has(U("PROBE_KEY"), 9) ==
          (env_key ? SA_STD_OK : SA_STD_ERR_PERMISSION_DENIED));
    /* Missing key is not in any allow-list: gate denies there too. */
    int env_missing = trusted || !strcmp(mode, "env-allow") || !strcmp(mode, "env-audit")
        || !strcmp(mode, "managed-all");
    check("env_has_missing", sa_env_has(U("PROBE_MISSING_XYZ"), 17) ==
          (env_missing ? SA_STD_ERR_NOT_FOUND : SA_STD_ERR_PERMISSION_DENIED));
    h = sa_env_home_dir();
    check("env_home_dir", env_derived ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    h = sa_env_temp_dir();
    check("env_temp_dir", env_derived ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    h = sa_env_xdg_data_home_dir();
    check("env_xdg_data_home", env_derived ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    /* XDG_CONFIG_DIRS unset in fixture: constant default, no env read. */
    h = sa_env_xdg_config_dirs();
    check("env_xdg_config_dirs_default", h != 0);
    if (h) sa_env_buffer_free(h);
    h = sa_env_vars_json();
    check("env_vars_json", trusted ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    check("env_set_var", sa_env_set_var(U("PROBE_KEY"), 9, U("x"), 1) ==
          (trusted ? SA_STD_OK : SA_STD_ERR_PERMISSION_DENIED));

    const SaProcessArgv args[] = {{U("/bin/sh"), 7}, {U("-c"), 2},
                                  {U(script), strlen(script)}};
    uint64_t ph = 77; uint32_t code = 77;
    unlink(note);
    int rc = sa_std_process_run_cwd(args, 3, U(subdir), strlen(subdir), &ph);
    if (trusted) {
        check("spawn_run_cwd_rc", rc == SA_STD_OK && ph != 0);
        check("spawn_run_cwd_wait", sa_std_process_wait(ph, &code) == SA_STD_OK && code == 0);
        sa_std_process_close(ph);
        check("spawn_run_cwd_note_env_cwd", note_has("s3cr3t-value", subdir));
    } else {
        check("spawn_run_cwd_rc", rc == SA_STD_ERR_PERMISSION_DENIED && ph == 0);
        check("spawn_run_cwd_no_child", !note_exists());
    }
    ph = 77; unlink(note);
    rc = sa_std_process_spawn(args, 3, &ph);
    if (trusted) {
        check("spawn_rc", rc == SA_STD_OK && ph != 0);
        check("spawn_wait", sa_std_process_wait(ph, &code) == SA_STD_OK && code == 0);
        sa_std_process_close(ph);
        check("spawn_note_env", note_has("s3cr3t-value", work));
    } else {
        check("spawn_rc", rc == SA_STD_ERR_PERMISSION_DENIED && ph == 0);
        usleep(300000); check("spawn_no_child", !note_exists());
    }
    uint64_t out = 77, err = 77; code = 77; unlink(note);
    rc = sa_std_process_exec_capture_cwd(args, 3, U(subdir), strlen(subdir),
                                         &code, &out, &err);
    if (trusted) {
        check("spawn_exec_capture_cwd", rc == SA_STD_OK && code == 0);
        check("spawn_exec_capture_note", note_has("s3cr3t-value", subdir));
    } else {
        check("spawn_exec_capture_cwd", rc == SA_STD_ERR_PERMISSION_DENIED && out == 0 && err == 0);
        check("spawn_exec_capture_no_child", !note_exists());
    }
    if (out && out != 77) sa_std_close(out);
    if (err && err != 77) sa_std_close(err);
    /* chroot ext: denial before any child; trusted reaches fork, chroot
       to nonexistent fails in child -> exit 127. */
    ph = 77; unlink(note);
    const char *bad_root = "/nonexistent-55704-root";
    rc = sa_std_process_run_command_ext_chroot(args, 3, U(subdir), strlen(subdir), 1,
        NULL, 0, 0, 0, 0, 0, U(bad_root), strlen(bad_root), 1, &ph);
    if (trusted) {
        check("spawn_chroot_ext_rc", rc == SA_STD_OK && ph != 0);
        check("spawn_chroot_ext_child_127",
              sa_std_process_wait(ph, &code) == SA_STD_OK && code == 127);
        sa_std_process_close(ph);
        check("spawn_chroot_ext_no_note", !note_exists());
    } else {
        check("spawn_chroot_ext_rc", rc == SA_STD_ERR_PERMISSION_DENIED && ph == 0);
        check("spawn_chroot_ext_no_child", !note_exists());
    }
    rc = sa_fs_chroot(U(bad_root), strlen(bad_root));
    check("fs_chroot", trusted ? rc != SA_STD_ERR_PERMISSION_DENIED
                               : rc == SA_STD_ERR_PERMISSION_DENIED);
    printf("TOTAL %d FAILS %d\n", total, fails);
    return fails ? 1 : 0;
}
