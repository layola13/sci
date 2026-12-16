/* muse 55804 current_dir/exe/args gate probe (native).
   One process per policy mode; mode name in argv[1].
   Host-process info (cwd/exe/argv) cannot be confined by any category
   grant; same unconfined-host authority as sa_env_vars_json/mutators:
   only trusted ALLOW_ALL returns a handle / nonzero argc. */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "sa_std.h"
uint64_t sa_env_current_dir(void);
uint64_t sa_env_current_exe(void);
uint64_t sa_env_args_json(void);
uint64_t sa_env_argc(void);
uint64_t sa_deno_exec_path(void);
static int fails = 0, total = 0;
static void check(const char *name, int cond) {
    total++;
    if (cond) printf("PASS %s\n", name);
    else { printf("FAIL %s\n", name); fails++; }
}
int main(int argc, char **argv) {
    if (argc != 2) return 71;
    int trusted = !strcmp(argv[1], "allow-all");
    uint64_t h;
    h = sa_env_current_dir();
    check("env_current_dir", trusted ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    h = sa_deno_cwd();
    check("deno_cwd", trusted ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    h = sa_env_current_exe();
    check("env_current_exe", trusted ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    h = sa_deno_exec_path();
    check("deno_exec_path", trusted ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    h = sa_env_args_json();
    check("env_args_json", trusted ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    h = sa_deno_args_json();
    check("deno_args_json", trusted ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    check("env_argc", trusted ? sa_env_argc() >= 2 : sa_env_argc() == 0);
    /* control: vars_json already trusted-only (55704), unchanged */
    h = sa_env_vars_json();
    check("env_vars_json_control", trusted ? h != 0 : h == 0);
    if (h) sa_env_buffer_free(h);
    printf("total=%d fails=%d\n", total, fails);
    return fails ? 1 : 0;
}
