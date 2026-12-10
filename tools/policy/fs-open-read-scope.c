/* Independent B-package fixture for sa_std_fs_open_read (Linux C ABI).
 *
 * Rule source (settled only): docs/host-authority.md RT-01 policy gate and
 * tools/policy/surface-ledger.tsv status policy-only-not-object-bound for
 * sa_std_fs_open_read. Three arms, each in its own process:
 *   none / deny    - no policy context / explicit fs deny: open is denied,
 *                    the permission error is returned and the out handle is
 *                    cleared to zero; the denial consumes nothing.
 *   managed/trusted - managed fs allow / explicitly trusted host: open
 *                    succeeds, the exact bytes read back, close succeeds,
 *                    and the same file re-opens after close.
 *   missing-object - managed fs allow, target absent: NOT_FOUND, not a
 *                    permission error, out handle cleared; a later open of
 *                    an existing file still works.
 * Scoped allow-list semantics for open are NOT asserted here: the ledger
 * records this entry as policy-only, not object-bound, so a scoped grant
 * stays unreviewed for this entrypoint. Only self-created ordinary files
 * in a fresh private directory are used; no operator files, no credentials.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "sa_std.h"

static int expect_open(const char *path, int want_rc) {
    uint64_t handle = 999;
    int rc = sa_std_fs_open_read((const uint8_t *)path, strlen(path), &handle);
    if (rc != want_rc) {
        fprintf(stderr, "open %s: rc %d, want %d\n", path, rc, want_rc);
        return 1;
    }
    if (want_rc == SA_STD_OK) {
        if (handle == 0) {
            fprintf(stderr, "open %s: zero handle on success\n", path);
            return 1;
        }
        if (sa_std_close(handle) != SA_STD_OK) {
            fprintf(stderr, "open %s: close failed\n", path);
            return 1;
        }
    } else if (handle != 0) {
        fprintf(stderr, "open %s: out handle %llu not cleared on rc %d\n",
                path, (unsigned long long)handle, rc);
        return 1;
    }
    return 0;
}

static int expect_read(const char *path, const char *want, uint64_t want_n) {
    uint64_t handle = 999;
    int rc = sa_std_fs_open_read((const uint8_t *)path, strlen(path), &handle);
    if (rc != SA_STD_OK || handle == 0) {
        fprintf(stderr, "read %s: open rc %d handle %llu\n",
                path, rc, (unsigned long long)handle);
        return 1;
    }
    uint8_t buf[64];
    uint64_t n = 999;
    rc = sa_std_read(handle, buf, sizeof buf, &n);
    if (rc != SA_STD_OK || n != want_n || memcmp(buf, want, want_n) != 0) {
        fprintf(stderr, "read %s: rc %d n %llu want %llu\n",
                path, rc, (unsigned long long)n, (unsigned long long)want_n);
        (void)sa_std_close(handle);
        return 1;
    }
    if (sa_std_close(handle) != SA_STD_OK) {
        fprintf(stderr, "read %s: close failed\n", path);
        return 1;
    }
    return 0;
}

/* Host-side check that the fixture file itself is untouched. */
static int expect_bytes_stdio(const char *path, const char *want) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        fprintf(stderr, "stdio %s: cannot open\n", path);
        return 1;
    }
    char buf[64];
    size_t n = fread(buf, 1, sizeof buf, f);
    int bad = ferror(f) || n != strlen(want) || memcmp(buf, want, n) != 0;
    fclose(f);
    if (bad) {
        fprintf(stderr, "stdio %s: content changed\n", path);
        return 1;
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 2) return 78;
    const char *mode = argv[1];
    if (!strcmp(mode, "none") || !strcmp(mode, "deny")) {
        if (expect_open("approved/note", SA_STD_ERR_PERMISSION_DENIED)) return 1;
        if (expect_open("other/note", SA_STD_ERR_PERMISSION_DENIED)) return 1;
        /* A denied open consumes nothing: same denial again, file intact. */
        if (expect_open("approved/note", SA_STD_ERR_PERMISSION_DENIED)) return 1;
        if (expect_bytes_stdio("approved/note", "alpha")) return 1;
        if (expect_bytes_stdio("other/note", "beta")) return 1;
    } else if (!strcmp(mode, "managed") || !strcmp(mode, "trusted")) {
        if (expect_read("approved/note", "alpha", 5)) return 2;
        if (expect_read("other/note", "beta", 4)) return 2;
        /* Close released the handle: the same file opens again. */
        if (expect_read("approved/note", "alpha", 5)) return 2;
        if (expect_bytes_stdio("approved/note", "alpha")) return 2;
        if (expect_bytes_stdio("other/note", "beta")) return 2;
    } else if (!strcmp(mode, "missing-object")) {
        if (expect_open("approved/not-yet-created", SA_STD_ERR_NOT_FOUND)) return 3;
        if (expect_open("other/not-yet-created", SA_STD_ERR_NOT_FOUND)) return 3;
        /* A not-found failure consumes nothing: existing files still open. */
        if (expect_read("approved/note", "alpha", 5)) return 3;
        if (expect_bytes_stdio("approved/note", "alpha")) return 3;
    } else {
        return 78;
    }
    printf("PASS open-read %s\n", mode);
    return 0;
}
