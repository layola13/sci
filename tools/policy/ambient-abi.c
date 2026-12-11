/* Normal, isolated C ABI client. Neither a shell nor an external program is
   involved: the only child is another copy of this fixture. */
#define _GNU_SOURCE
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "sa_std.h"
#define U(s) ((const uint8_t *)(s))
#define CHECK(e) do { if (!(e)) { fprintf(stderr, "failed line %d: %s\n", __LINE__, #e); return 70; } } while (0)
static int same_dir(struct stat a, struct stat b) { return a.st_dev == b.st_dev && a.st_ino == b.st_ino; }

int main(int argc, char **av) {
    const char *key = "SALA_FIXTURE_COLOR", *dest = "subdir";
    if (argc == 3 && !strcmp(av[1], "--write-note")) {
        /* Only our fixture variable and the current directory of this fixture.
           The note is a new ordinary file in the test-owned workspace. */
        char here[4096]; CHECK(getcwd(here, sizeof(here)) != NULL);
        const char *value = getenv(key); CHECK(value != NULL);
        FILE *f = fopen(av[2], "wx"); CHECK(f);
        CHECK(fprintf(f, "%s\n%s\n", value, here) > 0 && fclose(f) == 0);
        return 23;
    }
    CHECK(argc == 5);
    const char *mode = av[1], *api = av[2], *self = av[3], *note = av[4];
    const int trusted = !strcmp(mode, "trusted");
    const int expected = trusted ? SA_STD_OK : SA_STD_ERR_PERMISSION_DENIED;
    struct stat before, after, sub;
    CHECK(stat(".", &before) == 0 && stat(dest, &sub) == 0);
    CHECK(getenv(key) && !strcmp(getenv(key), "blue"));
    if (!strcmp(api, "sa_env_set_var") || !strcmp(api, "sa_deno_env_set")) {
        int rc = !strcmp(api, "sa_env_set_var")
            ? sa_env_set_var(U(key), strlen(key), U("green"), 5)
            : sa_deno_env_set(U(key), strlen(key), U("green"), 5);
        CHECK(rc == expected && getenv(key) && !strcmp(getenv(key), trusted ? "green" : "blue"));
        return 0;
    }
    if (!strcmp(api, "sa_env_remove_var") || !strcmp(api, "sa_deno_env_delete")) {
        int rc = !strcmp(api, "sa_env_remove_var") ? sa_env_remove_var(U(key), strlen(key))
            : sa_deno_env_delete(U(key), strlen(key));
        CHECK(rc == expected);
        CHECK(trusted ? getenv(key) == NULL : getenv(key) && !strcmp(getenv(key), "blue"));
        return 0;
    }
    if (!strcmp(api, "sa_env_set_current_dir") || !strcmp(api, "sa_deno_chdir")) {
        int rc = !strcmp(api, "sa_env_set_current_dir") ? sa_env_set_current_dir(U(dest), strlen(dest))
            : sa_deno_chdir(U(dest), strlen(dest));
        CHECK(rc == expected && stat(".", &after) == 0 && same_dir(trusted ? sub : before, after));
        return 0;
    }

    if (!strcmp(api, "sa_env_vars_json")) {
        uint64_t handle = sa_env_vars_json();
        if (!trusted) { CHECK(handle == 0); return 0; }
        CHECK(handle != 0);
        const uint8_t *data = sa_env_buffer_data(handle);
        uint64_t len = sa_env_buffer_len(handle);
        CHECK(data != NULL && len > 0);
        /* The exported table must actually carry the fixture variable. */
        int found = 0;
        for (uint64_t i = 0; i + strlen(key) <= len; ++i)
            if (!memcmp(data + i, key, strlen(key))) { found = 1; break; }
        CHECK(found);
        CHECK(sa_env_buffer_free(handle) == SA_STD_OK);
        return 0;
    }
    if (!strcmp(api, "sa_fs_chroot")) {
        /* Do not attempt to change a real filesystem root. This path never
           exists; trusted reaches an ordinary OS error, managed denies first. */
        const char *unused = "not-created-here";
        CHECK(access(unused,F_OK) != 0);
        int rc = sa_fs_chroot(U(unused), strlen(unused));
        CHECK(trusted ? (rc == SA_STD_ERR_NOT_FOUND || rc == SA_STD_ERR_ACCESS)
                      : rc == SA_STD_ERR_PERMISSION_DENIED);
        CHECK(stat(".", &after) == 0 && same_dir(before, after));
        return 0;
    }
    if (!strcmp(api, "sa_pty_spawn")) {
        const SaPtyArgvEntry entries[] = {{U(self),strlen(self)},{U("--write-note"),12},{U(note),strlen(note)}};
        uint64_t handle = 77;
        int rc = sa_pty_spawn(U(self),strlen(self),entries,3,80,24,&handle);
        CHECK(rc == expected);
        if (!trusted) { CHECK(handle == 0); return 0; }
        uint32_t done = 0; int32_t status = 0;
        for (int i = 0; i != 1500 && !done; ++i) {
            CHECK(sa_pty_try_wait(handle, &done, &status) == SA_STD_OK);
            if (!done) usleep(1000);
        }
        CHECK(done && status == 23 && sa_pty_close(handle) == SA_STD_OK);
        return 0;
    }

    const SaProcessArgv args[] = {{U(self),strlen(self)},{U("--write-note"),12},{U(note),strlen(note)}};
    /* The generated typed dispatch passes no IDs, groups, chroot, sessions
       or other special flags. Aliases are tested with the same ordinary job. */
    uint64_t h = 0, in = 0, out = 0, err = 0;
    uint32_t code = 0;
    int rc = SA_STD_ERR_INVALID_ARGUMENT;
#include "ambient-calls.inc"
    CHECK(rc == expected);
    CHECK(stat(".", &after) == 0 && same_dir(before, after));
    if (!trusted) { CHECK(h == 0 && in == 0 && out == 0 && err == 0 && code == 0); return 0; }
    if (in) CHECK(sa_std_close(in) == SA_STD_OK);
    if (h) { CHECK(sa_std_process_wait(h, &code) == SA_STD_OK); CHECK(sa_std_process_close(h) == SA_STD_OK); }
    CHECK(code == 23);
    if (out) CHECK(sa_std_close(out) == SA_STD_OK);
    if (err) CHECK(sa_std_close(err) == SA_STD_OK);
    return 0;
}
