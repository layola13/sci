/* Independent B-package fixture for sa_fs_file_seek (Linux C ABI).
 *
 * Rule source (settled only): tools/policy/surface-ledger.tsv line 127
 * (unreviewed) for sa_fs_file_seek. The entrypoint is a registry
 * lookup followed by a whence-dispatched seek (src/runtime/sa_std/fs.zig:184):
 *   - a never-issued handle (including 0, which no open ever returns)
 *     is refused with SA_STD_ERR_INVALID_HANDLE (getResourceLocked
 *     finds nothing);
 *   - handles 1/2/3 (SA_STD_STDIN/STDOUT/STDERR, consts.zig:33-37) are
 *     not file resources in the registry and are refused with
 *     SA_STD_ERR_INVALID_HANDLE;
 *   - whence 0 seeks to the absolute offset (f.seekTo);
 *   - whence 1 seeks relative to the current position (file_ops.zig:46
 *     fileSeekBy: cur + offset, negative result is error.InvalidArgument);
 *   - whence 2 seeks relative to the end (file_ops.zig:59
 *     fileSeekFromEnd: len + offset, negative result is
 *     error.InvalidArgument);
 *   - any other whence returns SA_STD_ERR_INVALID_ARGUMENT directly;
 *   - error.InvalidArgument maps to SA_STD_ERR_INVALID_ARGUMENT
 *     (core_misc.zig:78 mapError), so the negative-result arms and the
 *     bad-whence arm all report code 1.
 * The position is observed through sa_std_read (sa_std.h:409), which
 * reports the bytes read via out_read; the handle under test comes from
 * the gated sa_std_fs_open_write (src/runtime/sa_std/std_fs.zig:49,
 * RT-01; ledger line 299 unreviewed), opened with .read = true, so the
 * same handle is readable. Five arms, each in its own process:
 *   none / deny    - no policy context / explicit fs deny: open_write is
 *                    denied with the permission error and the handle stays
 *                    zero; seek of handle 0, of a never-issued handle,
 *                    and of the stdio handles 1/2/3 are all
 *                    INVALID_HANDLE and change nothing. A denied open
 *                    creates nothing and truncates nothing: existing
 *                    bytes intact, absent target stays absent.
 *   managed/trusted - managed fs allow / explicitly trusted host: open
 *                    with truncate=1 succeeds; "0123456789" lands; seek
 *                    SET 5 then read 5 gives "56789"; seek CUR -2 then
 *                    read 2 gives "89"; seek END -3 then read 3 gives
 *                    "789"; seek SET 0 then read 4 gives "0123"; seek
 *                    CUR 0 then read 2 gives "45"; seek SET 10 (EOF)
 *                    then read gives 0 bytes; whence 3, CUR -100 and
 *                    END -100 are all INVALID_ARGUMENT; close is OK;
 *                    seek after close is INVALID_HANDLE; the bytes read
 *                    back host-side as "0123456789"; the other fixture
 *                    file is untouched.
 *   missing-object - managed fs allow, target absent: open_write succeeds
 *                    and creates the file (createFile semantics, NOT a
 *                    NOT_FOUND case, unlike open_read); "fresh" lands;
 *                    seek SET 2 then read 3 gives "esh"; seek END 0
 *                    then read gives 0 bytes; close is OK; seek after
 *                    close is INVALID_HANDLE; the written bytes land and
 *                    read back exactly.
 * NOT covered here: whence 0 with a negative offset -- the Zig side
 * casts it with @intCast to u64 (fs.zig:184) and the wrap/trap
 * behaviour in this ReleaseFast build is unverified, so no assertion
 * is made about it; seek of non-file resources (buffers, sockets,
 * processes) -- only file handles from open_write are exercised;
 * scoped allow-list semantics for the open gate (unreviewed by design;
 * the open entry is recorded unreviewed).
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

static int expect_seek(uint64_t handle, uint32_t whence, int64_t offset, int want_rc) {
    int rc = sa_fs_file_seek(handle, whence, offset);
    if (rc != want_rc) {
        fprintf(stderr, "file_seek handle %llu whence %u offset %lld: rc %d, want %d\n",
                (unsigned long long)handle, whence, (long long)offset, rc, want_rc);
        return 1;
    }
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

/* Read exactly want_n bytes and compare them with want; want_n may be 0. */
static int expect_read(uint64_t handle, const char *want, uint64_t want_n) {
    uint8_t buf[64];
    uint64_t n = 999;
    memset(buf, 0, sizeof buf);
    /* Cap the read at want_n: a larger cap would drain to EOF. */
    int rc = sa_std_read(handle, buf, want_n, &n);
    if (rc != SA_STD_OK) {
        fprintf(stderr, "std_read handle %llu: rc %d, want %d\n",
                (unsigned long long)handle, rc, SA_STD_OK);
        return 1;
    }
    if (n != want_n) {
        fprintf(stderr, "std_read handle %llu: got %llu bytes, want %llu\n",
                (unsigned long long)handle, (unsigned long long)n, (unsigned long long)want_n);
        return 1;
    }
    if (want_n > 0 && memcmp(buf, want, (size_t)want_n) != 0) {
        fprintf(stderr, "std_read handle %llu: bytes mismatch\n", (unsigned long long)handle);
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
        if (expect_seek(0, 0, 0, SA_STD_ERR_INVALID_HANDLE)) return 1;
        if (expect_seek(999999, 0, 0, SA_STD_ERR_INVALID_HANDLE)) return 1;
        if (expect_seek(1, 0, 0, SA_STD_ERR_INVALID_HANDLE)) return 1;
        if (expect_seek(2, 0, 0, SA_STD_ERR_INVALID_HANDLE)) return 1;
        if (expect_seek(3, 0, 0, SA_STD_ERR_INVALID_HANDLE)) return 1;
        /* A denied open creates nothing and truncates nothing. */
        if (expect_bytes_stdio("approved/note", "alpha-beta")) return 1;
        if (expect_bytes_stdio("other/note", "gamma-delta")) return 1;
        if (expect_absent_stdio("approved/not-yet-created")) return 1;
    } else if (!strcmp(mode, "managed") || !strcmp(mode, "trusted")) {
        if (expect_open_write("approved/note", 1, SA_STD_OK, &handle)) return 2;
        if (expect_write(handle, (const uint8_t *)"0123456789", 10, SA_STD_OK)) return 2;
        /* SET 5 -> read "56789"; CUR -2 -> read "89"; END -3 -> "789". */
        if (expect_seek(handle, 0, 5, SA_STD_OK)) return 2;
        if (expect_read(handle, "56789", 5)) return 2;
        if (expect_seek(handle, 1, -2, SA_STD_OK)) return 2;
        if (expect_read(handle, "89", 2)) return 2;
        if (expect_seek(handle, 2, -3, SA_STD_OK)) return 2;
        if (expect_read(handle, "789", 3)) return 2;
        /* SET 0 -> "0123"; CUR 0 stays -> "45"; SET 10 is EOF -> 0 bytes. */
        if (expect_seek(handle, 0, 0, SA_STD_OK)) return 2;
        if (expect_read(handle, "0123", 4)) return 2;
        if (expect_seek(handle, 1, 0, SA_STD_OK)) return 2;
        if (expect_read(handle, "45", 2)) return 2;
        if (expect_seek(handle, 0, 10, SA_STD_OK)) return 2;
        if (expect_read(handle, "", 0)) return 2;
        /* Bad whence and negative-result seeks are INVALID_ARGUMENT. */
        if (expect_seek(handle, 3, 0, SA_STD_ERR_INVALID_ARGUMENT)) return 2;
        if (expect_seek(handle, 1, -100, SA_STD_ERR_INVALID_ARGUMENT)) return 2;
        if (expect_seek(handle, 2, -100, SA_STD_ERR_INVALID_ARGUMENT)) return 2;
        /* Close takes the handle out of the registry; seek after close is invalid. */
        if (expect_close(handle, SA_STD_OK)) return 2;
        if (expect_seek(handle, 0, 0, SA_STD_ERR_INVALID_HANDLE)) return 2;
        if (expect_bytes_stdio("approved/note", "0123456789")) return 2;
        if (expect_bytes_stdio("other/note", "gamma-delta")) return 2;
    } else if (!strcmp(mode, "missing-object")) {
        /* Managed allow, target absent: open_write creates the file. */
        if (expect_open_write("approved/not-yet-created", 1, SA_STD_OK, &handle)) return 3;
        if (expect_write(handle, (const uint8_t *)"fresh", 5, SA_STD_OK)) return 3;
        if (expect_seek(handle, 0, 2, SA_STD_OK)) return 3;
        if (expect_read(handle, "esh", 3)) return 3;
        if (expect_seek(handle, 2, 0, SA_STD_OK)) return 3;
        if (expect_read(handle, "", 0)) return 3;
        if (expect_close(handle, SA_STD_OK)) return 3;
        if (expect_seek(handle, 0, 0, SA_STD_ERR_INVALID_HANDLE)) return 3;
        if (expect_bytes_stdio("approved/not-yet-created", "fresh")) return 3;
    } else {
        return 78;
    }
    printf("PASS file-seek %s\n", mode);
    return 0;
}
