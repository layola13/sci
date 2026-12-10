/* Deny-arm probe for three fs open entrypoints that bypass the RT-01
 * policy gate (B package, Linux C ABI).
 *
 * Rule source: muse ruling 46156 — do NOT add the gate (a new permission
 * rule goes back to dot via the textbook); instead record the gap with a
 * falsifying probe. First-hand code reading: sa_std_fs_open_create_excl
 * (src/runtime/sa_std/std_fs.zig:159-170) and sa_std_fs_open_options
 * (:146-157) call saFsOpenFile (src/runtime/sa_std/fs.zig:67-94) with no
 * policyAllows check, unlike open_read (:41) and open_write (:53);
 * sa_fs_file_open (src/runtime/sa_std/fs.zig) uses the same ungated path.
 *
 * Expected outcome (the gap): under no policy and under explicit fs deny,
 * all three calls SUCCEED and create the file — the deny arm fails to
 * deny. The probe exits 0 and prints GAP-CONFIRMED when it observes
 * exactly that; it exits nonzero if any call is denied (gap closed) or
 * errors otherwise. Managed/trusted arms are controls: the same calls
 * succeed under allow. Only self-created ordinary files in a fresh
 * private directory are used; no operator files, no credentials.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "sa_std.h"

static int expect_exists_stdio(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        fprintf(stderr, "stdio %s: not created\n", path);
        return 1;
    }
    fclose(f);
    return 0;
}

static int expect_create_excl(const char *path) {
    uint64_t handle = 999;
    int rc = sa_std_fs_open_create_excl((const uint8_t *)path, strlen(path), &handle);
    if (rc != SA_STD_OK || handle == 0) {
        fprintf(stderr, "create_excl %s: rc %d handle %llu (want OK + handle)\n",
                path, rc, (unsigned long long)handle);
        return 1;
    }
    if (sa_std_close(handle) != SA_STD_OK) {
        fprintf(stderr, "create_excl %s: close failed\n", path);
        return 1;
    }
    return expect_exists_stdio(path);
}

static int expect_open_options(const char *path) {
    uint64_t handle = 999;
    /* flags 1|2|4 = read|write|create, mode 0666, no custom flags. */
    int rc = sa_std_fs_open_options((const uint8_t *)path, strlen(path),
                                    1 | 2 | 4, 0666, 0, &handle);
    if (rc != SA_STD_OK || handle == 0) {
        fprintf(stderr, "open_options %s: rc %d handle %llu (want OK + handle)\n",
                path, rc, (unsigned long long)handle);
        return 1;
    }
    if (sa_std_close(handle) != SA_STD_OK) {
        fprintf(stderr, "open_options %s: close failed\n", path);
        return 1;
    }
    return expect_exists_stdio(path);
}

static int expect_file_open(const char *path) {
    /* Returns a handle (>= 1) on success, an error code on failure. */
    int rc = sa_fs_file_open((const uint8_t *)path, strlen(path), 1 | 2 | 4);
    if (rc <= 0) {
        fprintf(stderr, "file_open %s: rc %d (want a handle)\n", path, rc);
        return 1;
    }
    if (sa_std_close((uint64_t)rc) != SA_STD_OK) {
        fprintf(stderr, "file_open %s: close failed\n", path);
        return 1;
    }
    return expect_exists_stdio(path);
}

int main(int argc, char **argv) {
    if (argc != 2) return 78;
    const char *mode = argv[1];
    char excl[64], opts[64], fopen[64];
    snprintf(excl, sizeof excl, "%s-excl", mode);
    snprintf(opts, sizeof opts, "%s-opts", mode);
    snprintf(fopen, sizeof fopen, "%s-fopen", mode);
    if (!strcmp(mode, "none") || !strcmp(mode, "deny")) {
        /* Gap: deny does not deny — each call succeeds and creates. */
        if (expect_create_excl(excl)) return 1;
        if (expect_open_options(opts)) return 1;
        if (expect_file_open(fopen)) return 1;
        printf("GAP-CONFIRMED %s: deny did not deny (create_excl/open_options/file_open all created)\n", mode);
    } else if (!strcmp(mode, "managed") || !strcmp(mode, "trusted")) {
        /* Control: the same calls succeed under allow. */
        if (expect_create_excl(excl)) return 2;
        if (expect_open_options(opts)) return 2;
        if (expect_file_open(fopen)) return 2;
        printf("PASS ungated-probe %s (control)\n", mode);
    } else {
        return 78;
    }
    return 0;
}
