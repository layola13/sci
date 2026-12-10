/* Independent B-package fixture for sa_fs_file_write_all (Linux C ABI).
 *
 * Rule source (settled only): tools/policy/surface-ledger.tsv line 132
 * (unreviewed) for sa_fs_file_write_all. The entrypoint is a thin delegate
 * to sa_io_write_all (src/runtime/sa_std/io.zig:82) -- literally the same
 * body as sa_fs_file_write (src/runtime/sa_std/fs.zig:126; this entry is
 * fs.zig:130), which calls sa_std_write (src/runtime/sa_std/io_plan.zig:171)
 * and collapses every non-OK status to SA_STD_ERR_IO:
 * `if (status != SA_STD_OK or written != len) return finish(SA_STD_ERR_IO)`.
 * sa_std_write validates the buffer first (constBytes in hub.zig:83: a null
 * data slot with len > 0 is INVALID_ARGUMENT, len 0 takes the empty slice)
 * and then the handle (writeHandle, io_plan.zig:131: an unregistered or
 * closed handle is INVALID_HANDLE; a file handle writes through the file_fd
 * loop until all bytes land). Observable through THIS entrypoint are
 * therefore only OK and ERR_IO: the argument error, the handle error, and
 * the EBADF from writing a read-only handle are all collapsed to ERR_IO by
 * write_all (verified by probe before the sibling file-write fixture was
 * written: null len 3 on a valid handle is ERR_IO, not INVALID_ARGUMENT;
 * write after close is ERR_IO, not INVALID_HANDLE). A len-0 write is OK on
 * any valid handle, even a read-only one: the empty slice never reaches the
 * syscall (writeHandle file_fd loop runs zero times, written == len).
 * The handle under test comes from the gated sa_std_fs_open_write
 * (src/runtime/sa_std/std_fs.zig:49, RT-01; ledger line 299 unreviewed),
 * so the deny arms also cover the open gate. Five arms, each in its own
 * process:
 *   none / deny    - no policy context / explicit fs deny: open_write is
 *                    denied with the permission error and the handle stays
 *                    zero; writes on handle 0, on a never-issued handle,
 *                    and with a null data slot are all ERR_IO; a null
 *                    data slot with len 0 on handle 0 is ERR_IO (the
 *                    empty slice reaches the handle check, which fails).
 *                    A denied open creates nothing and truncates nothing:
 *                    existing bytes intact, absent target stays absent.
 *   managed/trusted - managed fs allow / explicitly trusted host: open
 *                    with truncate=1 succeeds; sequential writes land
 *                    exactly ("hello" then " world" read back host-side
 *                    as "hello world"); a len-0 write is OK; a null data
 *                    slot with len > 0 is ERR_IO while a null data slot
 *                    with len 0 is OK; a write on a read-only handle is
 *                    ERR_IO and leaves the bytes untouched (while a len-0
 *                    write on that same read-only handle is OK); after
 *                    close a write is ERR_IO; the other fixture file is
 *                    untouched.
 *   missing-object - managed fs allow, target absent: open_write succeeds
 *                    and creates the file (createFile semantics, NOT a
 *                    NOT_FOUND case, unlike open_read); the written bytes
 *                    land and read back exactly.
 * NOT covered here: scoped allow-list semantics for the open gate
 * (unreviewed by design; the open entry is recorded unreviewed).
 * Sibling entry sa_fs_file_write (ledger line 131) is covered by the
 * file-write fixture (311ec44f); this fixture records the separate
 * write_all entrypoint only -- no behaviour difference is expected or
 * asserted beyond the entrypoint identity.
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

static int expect_write(uint64_t handle, const uint8_t *data, uint64_t len, int want_rc) {
    int rc = sa_fs_file_write_all(handle, data, len);
    if (rc != want_rc) {
        fprintf(stderr, "file_write_all handle %llu len %llu: rc %d, want %d\n",
                (unsigned long long)handle, (unsigned long long)len, rc, want_rc);
        return 1;
    }
    return 0;
}

static int expect_write_str(uint64_t handle, const char *s) {
    return expect_write(handle, (const uint8_t *)s, strlen(s), SA_STD_OK);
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
        /* Every failure through write_all collapses to ERR_IO. */
        if (expect_write(0, (const uint8_t *)"x", 1, SA_STD_ERR_IO)) return 1;
        if (expect_write(999999, (const uint8_t *)"x", 1, SA_STD_ERR_IO)) return 1;
        if (expect_write(0, NULL, 8, SA_STD_ERR_IO)) return 1;
        if (expect_write(999999, NULL, 8, SA_STD_ERR_IO)) return 1;
        /* Len 0 takes the empty slice, so the handle check is reached. */
        if (expect_write(0, NULL, 0, SA_STD_ERR_IO)) return 1;
        /* A denied open creates nothing and truncates nothing. */
        if (expect_bytes_stdio("approved/note", "alpha-beta")) return 1;
        if (expect_bytes_stdio("other/note", "gamma-delta")) return 1;
        if (expect_absent_stdio("approved/not-yet-created")) return 1;
    } else if (!strcmp(mode, "managed") || !strcmp(mode, "trusted")) {
        if (expect_open_write("approved/note", 1, SA_STD_OK, &handle)) return 2;
        /* Sequential writes advance the position. */
        if (expect_write_str(handle, "hello")) return 2;
        if (expect_write_str(handle, " world")) return 2;
        /* Len 0 is OK and writes nothing. */
        if (expect_write(handle, (const uint8_t *)"", 0, SA_STD_OK)) return 2;
        /* Null data slot: len > 0 is ERR_IO, len 0 is OK. */
        if (expect_write(handle, NULL, 3, SA_STD_ERR_IO)) return 2;
        if (expect_write(handle, NULL, 0, SA_STD_OK)) return 2;
        /* A write on a read-only handle is ERR_IO and changes nothing;
         * a len-0 write on that same handle is OK. */
        uint64_t ro = 0;
        int rc = sa_std_fs_open_read((const uint8_t *)"approved/note", strlen("approved/note"), &ro);
        if (rc != SA_STD_OK || ro == 0) {
            fprintf(stderr, "open_read for readonly probe: rc %d handle %llu\n",
                    rc, (unsigned long long)ro);
            return 2;
        }
        if (expect_write(ro, (const uint8_t *)"x", 1, SA_STD_ERR_IO)) return 2;
        if (expect_write(ro, NULL, 0, SA_STD_OK)) return 2;
        if (sa_std_close(ro) != SA_STD_OK) {
            fprintf(stderr, "close readonly failed\n");
            return 2;
        }
        if (expect_bytes_stdio("approved/note", "hello world")) return 2;
        /* After close the handle is invalid (collapsed to ERR_IO). */
        if (sa_std_close(handle) != SA_STD_OK) {
            fprintf(stderr, "close failed\n");
            return 2;
        }
        if (expect_write(handle, (const uint8_t *)"x", 1, SA_STD_ERR_IO)) return 2;
        if (expect_bytes_stdio("approved/note", "hello world")) return 2;
        if (expect_bytes_stdio("other/note", "gamma-delta")) return 2;
    } else if (!strcmp(mode, "missing-object")) {
        /* Managed allow, target absent: open_write creates the file. */
        if (expect_open_write("approved/not-yet-created", 1, SA_STD_OK, &handle)) return 3;
        if (expect_write_str(handle, "fresh")) return 3;
        if (sa_std_close(handle) != SA_STD_OK) {
            fprintf(stderr, "close failed\n");
            return 3;
        }
        if (expect_bytes_stdio("approved/not-yet-created", "fresh")) return 3;
    } else {
        return 78;
    }
    printf("PASS file-write-all %s\n", mode);
    return 0;
}
