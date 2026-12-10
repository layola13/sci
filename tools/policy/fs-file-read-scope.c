/* Independent B-package fixture for sa_fs_file_read (Linux C ABI).
 *
 * Rule source (settled only): tools/policy/surface-ledger.tsv line 125
 * (unreviewed) for sa_fs_file_read. The entrypoint is a thin delegate to
 * sa_std_read (src/runtime/sa_std/io_plan.zig:179), which validates the
 * buffer first (mutBytes in core_misc2.zig:96: a null out slot with cap > 0
 * is INVALID_ARGUMENT, cap 0 takes the empty slice) and then the handle
 * (readHandleLocked: an unregistered, closed, or non-file handle is
 * INVALID_HANDLE; a file handle reads sequentially and returns OK with
 * zero bytes at EOF). The handle under test is obtained through the gated
 * sa_std_fs_open_read (std_fs.zig:37, RT-01; ledger line 298
 * policy-only-not-object-bound), so the deny arms also cover the open
 * gate. Five arms, each in its own process:
 *   none / deny    - no policy context / explicit fs deny: open is denied
 *                    with the permission error and the handle stays zero;
 *                    reads on handle 0 or on a never-issued handle are
 *                    INVALID_HANDLE; a null out slot with cap > 0 is
 *                    INVALID_ARGUMENT (the argument check precedes the
 *                    handle check); a null out slot with cap 0 reaches
 *                    the handle check and is INVALID_HANDLE. A denied
 *                    open leaves the fixture bytes untouched.
 *   managed/trusted - managed fs allow / explicitly trusted host: the
 *                    10-byte file reads back exactly in sequence (cap 3
 *                    "alp", cap 3 "ha-", cap 10 "beta" with the sentinel
 *                    past the short final read untouched); a read at EOF
 *                    is OK and leaves the buffer untouched; cap 0 is OK;
 *                    a null out slot with cap > 0 is INVALID_ARGUMENT
 *                    while a null out slot with cap 0 is OK; after close
 *                    a read is INVALID_HANDLE.
 *   missing-object - managed fs allow, target absent: open is NOT_FOUND
 *                    and the handle stays zero; reads on handle 0 follow
 *                    the same error order as the deny arms; the target
 *                    stays absent.
 * NOT covered here: sa_fs_file_read_exact (separate entry, ledger line
 * 126); scoped allow-list semantics (the open gate is recorded
 * policy-only, not object-bound, and this entry is unreviewed).
 * Only self-created ordinary files in a fresh private directory are used;
 * no operator files, no credentials.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "sa_std.h"

#define SENTINEL 0xA5

static int expect_open_read(const char *path, int want_rc, uint64_t *handle_out) {
    uint64_t handle = 999;
    int rc = sa_std_fs_open_read((const uint8_t *)path, strlen(path), &handle);
    if (rc != want_rc) {
        fprintf(stderr, "open_read %s: rc %d, want %d\n", path, rc, want_rc);
        return 1;
    }
    if (want_rc == SA_STD_OK) {
        if (handle == 0) {
            fprintf(stderr, "open_read %s: ok but handle is zero\n", path);
            return 1;
        }
    } else if (handle != 0) {
        fprintf(stderr, "open_read %s: failed rc %d but handle %llu, want 0\n",
                path, rc, (unsigned long long)handle);
        return 1;
    }
    *handle_out = handle;
    return 0;
}

static int expect_read(uint64_t handle, uint8_t *buf, uint64_t cap, int want_rc) {
    int rc = sa_fs_file_read(handle, buf, cap);
    if (rc != want_rc) {
        fprintf(stderr, "file_read handle %llu cap %llu: rc %d, want %d\n",
                (unsigned long long)handle, (unsigned long long)cap, rc, want_rc);
        return 1;
    }
    return 0;
}

/* Read cap bytes into a sentinel-filled buffer and check the exact prefix
 * plus the untouched sentinel past it. The entrypoint reports no byte
 * count, so the prefix/sentinel boundary is the observation. */
static int expect_read_prefix(uint64_t handle, const char *want, uint64_t cap) {
    uint8_t buf[16];
    memset(buf, SENTINEL, sizeof buf);
    if (expect_read(handle, buf, cap, SA_STD_OK)) return 1;
    size_t n = strlen(want);
    if (memcmp(buf, want, n) != 0) {
        fprintf(stderr, "file_read prefix: got %.*s, want %s\n", (int)n, buf, want);
        return 1;
    }
    for (size_t i = n; i < sizeof buf; i++) {
        if (buf[i] != SENTINEL) {
            fprintf(stderr, "file_read prefix: byte %zu touched past %s\n", i, want);
            return 1;
        }
    }
    return 0;
}

/* A read at EOF (or with cap 0) is OK and leaves the buffer untouched. */
static int expect_read_untouched(uint64_t handle, uint8_t *buf, uint64_t cap) {
    uint8_t before[16];
    if (buf) memcpy(before, buf, sizeof before);
    if (expect_read(handle, buf, cap, SA_STD_OK)) return 1;
    if (buf && memcmp(buf, before, sizeof before) != 0) {
        fprintf(stderr, "file_read untouched: buffer changed\n");
        return 1;
    }
    return 0;
}

/* Host-side check that the fixture file holds exactly the expected bytes. */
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

/* Host-side check that the path does not exist. */
static int expect_absent_stdio(const char *path) {
    FILE *f = fopen(path, "rb");
    if (f) {
        fclose(f);
        fprintf(stderr, "stdio %s: unexpectedly exists\n", path);
        return 1;
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 2) return 78;
    const char *mode = argv[1];
    uint8_t buf[16];
    uint64_t handle = 0;
    if (!strcmp(mode, "none") || !strcmp(mode, "deny")) {
        if (expect_open_read("approved/note", SA_STD_ERR_PERMISSION_DENIED, &handle)) return 1;
        memset(buf, SENTINEL, sizeof buf);
        if (expect_read(0, buf, 8, SA_STD_ERR_INVALID_HANDLE)) return 1;
        if (expect_read(999999, buf, 8, SA_STD_ERR_INVALID_HANDLE)) return 1;
        /* Argument check precedes handle check. */
        if (expect_read(0, NULL, 8, SA_STD_ERR_INVALID_ARGUMENT)) return 1;
        if (expect_read(999999, NULL, 8, SA_STD_ERR_INVALID_ARGUMENT)) return 1;
        /* Cap 0 takes the empty slice, so the handle check is reached. */
        if (expect_read(0, NULL, 0, SA_STD_ERR_INVALID_HANDLE)) return 1;
        /* A denied open leaves the fixture bytes untouched. */
        if (expect_bytes_stdio("approved/note", "alpha-beta")) return 1;
        if (expect_bytes_stdio("other/note", "gamma-delta")) return 1;
    } else if (!strcmp(mode, "managed") || !strcmp(mode, "trusted")) {
        if (expect_open_read("approved/note", SA_STD_OK, &handle)) return 2;
        /* Sequential reads advance the position; the short final read
         * leaves the sentinel past "beta" untouched. */
        if (expect_read_prefix(handle, "alp", 3)) return 2;
        if (expect_read_prefix(handle, "ha-", 3)) return 2;
        if (expect_read_prefix(handle, "beta", 10)) return 2;
        /* At EOF a read is OK and touches nothing. */
        memset(buf, SENTINEL, sizeof buf);
        if (expect_read_untouched(handle, buf, 8)) return 2;
        /* Cap 0 is OK and touches nothing. */
        memset(buf, SENTINEL, sizeof buf);
        if (expect_read_untouched(handle, buf, 0)) return 2;
        /* Null out slot: cap > 0 is INVALID_ARGUMENT, cap 0 is OK. */
        if (expect_read(handle, NULL, 8, SA_STD_ERR_INVALID_ARGUMENT)) return 2;
        if (expect_read(handle, NULL, 0, SA_STD_OK)) return 2;
        /* After close the handle is invalid. */
        if (sa_std_close(handle) != SA_STD_OK) {
            fprintf(stderr, "close failed\n");
            return 2;
        }
        memset(buf, SENTINEL, sizeof buf);
        if (expect_read(handle, buf, 8, SA_STD_ERR_INVALID_HANDLE)) return 2;
    } else if (!strcmp(mode, "missing-object")) {
        /* Managed allow, target absent: open is NOT_FOUND, handle zero. */
        if (expect_open_read("approved/not-yet-created", SA_STD_ERR_NOT_FOUND, &handle)) return 3;
        memset(buf, SENTINEL, sizeof buf);
        if (expect_read(0, buf, 8, SA_STD_ERR_INVALID_HANDLE)) return 3;
        if (expect_read(0, NULL, 8, SA_STD_ERR_INVALID_ARGUMENT)) return 3;
        if (expect_read(0, NULL, 0, SA_STD_ERR_INVALID_HANDLE)) return 3;
        if (expect_absent_stdio("approved/not-yet-created")) return 3;
    } else {
        return 78;
    }
    printf("PASS file-read %s\n", mode);
    return 0;
}
