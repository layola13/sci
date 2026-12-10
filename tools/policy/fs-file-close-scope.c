/* Independent B-package fixture for sa_fs_file_close (Linux C ABI).
 *
 * Rule source (settled only): tools/policy/surface-ledger.tsv line 121
 * (unreviewed) for sa_fs_file_close. The entrypoint is a thin delegate
 * to sa_std_close (src/runtime/sa_std/fs.zig:114; sa_std_close in
 * src/runtime/sa_std/spawn.zig:521):
 *   - handles 1/2/3 (SA_STD_STDIN/STDOUT/STDERR, consts.zig:33-37) are
 *     refused with SA_STD_ERR_INVALID_HANDLE before any lookup;
 *   - a never-issued handle (including 0, which no open ever returns)
 *     is refused with SA_STD_ERR_INVALID_HANDLE (takeResourceLocked
 *     finds nothing);
 *   - a valid handle is taken out of the registry and closed, returning
 *     SA_STD_OK; a second close of the same handle is therefore
 *     SA_STD_ERR_INVALID_HANDLE -- the resource is already gone.
 * The handle under test comes from the gated sa_std_fs_open_write
 * (src/runtime/sa_std/std_fs.zig:49, RT-01; ledger line 299 unreviewed)
 * or sa_std_fs_open_read, so the deny arms also cover the open gate.
 * Five arms, each in its own process:
 *   none / deny    - no policy context / explicit fs deny: open_write is
 *                    denied with the permission error and the handle stays
 *                    zero; closes of handle 0, of a never-issued handle,
 *                    and of the stdio handles 1/2/3 are all
 *                    INVALID_HANDLE and change nothing. A denied open
 *                    creates nothing and truncates nothing: existing
 *                    bytes intact, absent target stays absent.
 *   managed/trusted - managed fs allow / explicitly trusted host: open
 *                    with truncate=1 succeeds; writes land ("hello"
 *                    then " world"); close is OK; a second close of the
 *                    same handle is INVALID_HANDLE; a write after close
 *                    is ERR_IO (the write_all collapse, already covered
 *                    by the sibling file-write-all fixture 068b668b);
 *                    the bytes read back host-side as "hello world"; a
 *                    read-only handle closes OK and its second close is
 *                    INVALID_HANDLE; the other fixture file is untouched.
 *   missing-object - managed fs allow, target absent: open_write succeeds
 *                    and creates the file (createFile semantics, NOT a
 *                    NOT_FOUND case, unlike open_read); close is OK, a
 *                    second close is INVALID_HANDLE, and the written
 *                    bytes land and read back exactly.
 * NOT covered here: scoped allow-list semantics for the open gate
 * (unreviewed by design; the open entry is recorded unreviewed); close
 * of non-file resources (buffers, sockets, processes) -- only file
 * handles from open_write/open_read are exercised.
 * Only self-created ordinary files in a fresh private directory are used;
 * no operator files, no credentials.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "sa_std.h"

static int expect_open_write(const char *path, uint32_t truncate, int want_rc, uint64_t *handle_out) {
    uint64_t handle = 999;
    int rc = sa_std_fs_open_write((const uint8_t *)path, strlen(path), truncate, &handle);
    if (rc != want_rc) {
        fprintf(stderr, "open_write %s truncate=%u: rc %d, want %d\n",
                path, truncate, rc, want_rc);
        return 1;
    }
    if (want_rc == SA_STD_OK) {
        if (handle == 0) {
            fprintf(stderr, "open_write %s: ok but handle is zero\n", path);
            return 1;
        }
    } else if (handle != 0) {
        fprintf(stderr, "open_write %s: failed rc %d but handle %llu, want 0\n",
                path, rc, (unsigned long long)handle);
        return 1;
    }
    *handle_out = handle;
    return 0;
}

static int expect_close(uint64_t handle, int want_rc) {
    int rc = sa_fs_file_close(handle);
    if (rc != want_rc) {
        fprintf(stderr, "file_close handle %llu: rc %d, want %d\n",
                (unsigned long long)handle, rc, want_rc);
        return 1;
    }
    return 0;
}

static int expect_write(uint64_t handle, const uint8_t *data, uint64_t len, int want_rc) {
    int rc = sa_fs_file_write_all(handle, data, len);
    if (rc != want_rc) {
        fprintf(stderr, "file_write_all handle %llu len %llu: rc %d, want %d\n",
                (unsigned long long)handle, (unsigned long long)len, rc, want_rc);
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
    uint64_t handle = 0;
    if (!strcmp(mode, "none") || !strcmp(mode, "deny")) {
        if (expect_open_write("approved/note", 1, SA_STD_ERR_PERMISSION_DENIED, &handle)) return 1;
        if (expect_open_write("approved/not-yet-created", 1, SA_STD_ERR_PERMISSION_DENIED, &handle)) return 1;
        /* Never-issued handles and the stdio guard are all INVALID_HANDLE. */
        if (expect_close(0, SA_STD_ERR_INVALID_HANDLE)) return 1;
        if (expect_close(999999, SA_STD_ERR_INVALID_HANDLE)) return 1;
        if (expect_close(1, SA_STD_ERR_INVALID_HANDLE)) return 1;
        if (expect_close(2, SA_STD_ERR_INVALID_HANDLE)) return 1;
        if (expect_close(3, SA_STD_ERR_INVALID_HANDLE)) return 1;
        /* A denied open creates nothing and truncates nothing. */
        if (expect_bytes_stdio("approved/note", "alpha-beta")) return 1;
        if (expect_bytes_stdio("other/note", "gamma-delta")) return 1;
        if (expect_absent_stdio("approved/not-yet-created")) return 1;
    } else if (!strcmp(mode, "managed") || !strcmp(mode, "trusted")) {
        if (expect_open_write("approved/note", 1, SA_STD_OK, &handle)) return 2;
        if (expect_write(handle, (const uint8_t *)"hello", 5, SA_STD_OK)) return 2;
        if (expect_write(handle, (const uint8_t *)" world", 6, SA_STD_OK)) return 2;
        /* First close is OK; the handle is gone, so the second is invalid. */
        if (expect_close(handle, SA_STD_OK)) return 2;
        if (expect_close(handle, SA_STD_ERR_INVALID_HANDLE)) return 2;
        /* After close the handle is invalid (collapsed to ERR_IO by write_all). */
        if (expect_write(handle, (const uint8_t *)"x", 1, SA_STD_ERR_IO)) return 2;
        if (expect_bytes_stdio("approved/note", "hello world")) return 2;
        /* A read-only handle closes OK, and its second close is invalid. */
        uint64_t ro = 0;
        int rc = sa_std_fs_open_read((const uint8_t *)"approved/note", strlen("approved/note"), &ro);
        if (rc != SA_STD_OK || ro == 0) {
            fprintf(stderr, "open_read for readonly probe: rc %d handle %llu\n",
                    rc, (unsigned long long)ro);
            return 2;
        }
        if (expect_close(ro, SA_STD_OK)) return 2;
        if (expect_close(ro, SA_STD_ERR_INVALID_HANDLE)) return 2;
        if (expect_bytes_stdio("approved/note", "hello world")) return 2;
        if (expect_bytes_stdio("other/note", "gamma-delta")) return 2;
    } else if (!strcmp(mode, "missing-object")) {
        /* Managed allow, target absent: open_write creates the file. */
        if (expect_open_write("approved/not-yet-created", 1, SA_STD_OK, &handle)) return 3;
        if (expect_write(handle, (const uint8_t *)"fresh", 5, SA_STD_OK)) return 3;
        if (expect_close(handle, SA_STD_OK)) return 3;
        if (expect_close(handle, SA_STD_ERR_INVALID_HANDLE)) return 3;
        if (expect_bytes_stdio("approved/not-yet-created", "fresh")) return 3;
    } else {
        return 78;
    }
    printf("PASS file-close %s\n", mode);
    return 0;
}
