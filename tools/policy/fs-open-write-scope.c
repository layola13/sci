/* Independent B-package fixture for sa_std_fs_open_write (Linux C ABI).
 *
 * Rule source (settled only): docs/host-authority.md RT-01 policy gate and
 * tools/policy/surface-ledger.tsv line 299 (unreviewed) for
 * sa_std_fs_open_write. Three arms, each in its own process:
 *   none / deny    - no policy context / explicit fs deny: open is denied,
 *                    the permission error is returned and the out handle is
 *                    cleared to zero; the denial creates nothing and
 *                    truncates nothing: existing bytes intact, absent target
 *                    stays absent.
 *   managed/trusted - managed fs allow / explicitly trusted host: open
 *                    succeeds; truncate=1 drops old bytes, truncate=0
 *                    keeps them; bytes written land and read back exactly;
 *                    close succeeds and the same file re-opens.
 *   missing-object - managed fs allow, target absent: createFile semantics,
 *                    open succeeds and creates the file (NOT a NOT_FOUND
 *                    case, unlike open_read); written bytes land; a later
 *                    open of an existing file still works.
 * Scoped allow-list semantics for open are NOT asserted here: the ledger
 * records the sibling open_read as policy-only, not object-bound, and this
 * entry is unreviewed, so a scoped grant stays unreviewed for this
 * entrypoint. Only self-created ordinary files in a fresh private
 * directory are used; no operator files, no credentials.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "sa_std.h"

static int expect_open_write(const char *path, uint32_t truncate, int want_rc) {
    uint64_t handle = 999;
    int rc = sa_std_fs_open_write((const uint8_t *)path, strlen(path), truncate, &handle);
    if (rc != want_rc) {
        fprintf(stderr, "open_write %s truncate=%u: rc %d, want %d\n",
                path, truncate, rc, want_rc);
        return 1;
    }
    if (want_rc == SA_STD_OK) {
        if (handle == 0) {
            fprintf(stderr, "open_write %s: zero handle on success\n", path);
            return 1;
        }
        if (sa_std_close(handle) != SA_STD_OK) {
            fprintf(stderr, "open_write %s: close failed\n", path);
            return 1;
        }
    } else if (handle != 0) {
        fprintf(stderr, "open_write %s: out handle %llu not cleared on rc %d\n",
                path, (unsigned long long)handle, rc);
        return 1;
    }
    return 0;
}

static int expect_write_readback(const char *path, uint32_t truncate,
                                 const char *written, const char *want) {
    uint64_t handle = 999;
    int rc = sa_std_fs_open_write((const uint8_t *)path, strlen(path), truncate, &handle);
    if (rc != SA_STD_OK || handle == 0) {
        fprintf(stderr, "write %s: open rc %d handle %llu\n",
                path, rc, (unsigned long long)handle);
        return 1;
    }
    uint64_t n = 999;
    rc = sa_std_write(handle, (const uint8_t *)written, strlen(written), &n);
    if (rc != SA_STD_OK || n != strlen(written)) {
        fprintf(stderr, "write %s: rc %d n %llu want %llu\n",
                path, rc, (unsigned long long)n, (unsigned long long)strlen(written));
        (void)sa_std_close(handle);
        return 1;
    }
    if (sa_std_close(handle) != SA_STD_OK) {
        fprintf(stderr, "write %s: close failed\n", path);
        return 1;
    }
    /* Read back through the read entrypoint: exact bytes, exact length. */
    handle = 999;
    rc = sa_std_fs_open_read((const uint8_t *)path, strlen(path), &handle);
    if (rc != SA_STD_OK || handle == 0) {
        fprintf(stderr, "readback %s: open rc %d handle %llu\n",
                path, rc, (unsigned long long)handle);
        return 1;
    }
    uint8_t buf[64];
    n = 999;
    rc = sa_std_read(handle, buf, sizeof buf, &n);
    if (rc != SA_STD_OK || n != strlen(want) || memcmp(buf, want, n) != 0) {
        fprintf(stderr, "readback %s: rc %d n %llu want %llu\n",
                path, rc, (unsigned long long)n, (unsigned long long)strlen(want));
        (void)sa_std_close(handle);
        return 1;
    }
    if (sa_std_close(handle) != SA_STD_OK) {
        fprintf(stderr, "readback %s: close failed\n", path);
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
    if (!strcmp(mode, "none") || !strcmp(mode, "deny")) {
        if (expect_open_write("approved/note", 1, SA_STD_ERR_PERMISSION_DENIED)) return 1;
        if (expect_open_write("approved/newfile", 0, SA_STD_ERR_PERMISSION_DENIED)) return 1;
        if (expect_open_write("other/note", 0, SA_STD_ERR_PERMISSION_DENIED)) return 1;
        /* A denied open creates nothing and truncates nothing. */
        if (expect_open_write("approved/note", 1, SA_STD_ERR_PERMISSION_DENIED)) return 1;
        if (expect_bytes_stdio("approved/note", "alpha")) return 1;
        if (expect_bytes_stdio("other/note", "beta")) return 1;
        if (expect_absent_stdio("approved/newfile")) return 1;
    } else if (!strcmp(mode, "managed") || !strcmp(mode, "trusted")) {
        /* truncate=1 drops the old bytes; truncate=0 keeps them. */
        if (expect_write_readback("approved/note", 1, "ALPHA!", "ALPHA!")) return 2;
        if (expect_write_readback("other/note", 0, "XY", "XYta")) return 2;
        /* Close released the handle: the same file opens and reads again.
         * truncate=0 writes at offset 0, overwriting the first byte. */
        if (expect_write_readback("approved/note", 0, "!", "!LPHA!")) return 2;
        if (expect_bytes_stdio("approved/note", "!LPHA!")) return 2;
        if (expect_bytes_stdio("other/note", "XYta")) return 2;
    } else if (!strcmp(mode, "missing-object")) {
        /* createFile semantics: a missing target is created, not NOT_FOUND. */
        if (expect_write_readback("approved/not-yet-created", 0, "fresh", "fresh")) return 3;
        if (expect_write_readback("other/not-yet-created", 1, "new", "new")) return 3;
        /* A created file does not disturb existing files: create a fresh
         * file, then re-open it (truncate=0 overwrites at offset 0, so
         * "orig" becomes "!rig"). Self-contained: earlier modes in this
         * script mutate approved/note, so it is not asserted here. */
        if (expect_write_readback("approved/fresh-note", 1, "orig", "orig")) return 3;
        if (expect_write_readback("approved/fresh-note", 0, "!", "!rig")) return 3;
        if (expect_bytes_stdio("approved/not-yet-created", "fresh")) return 3;
        if (expect_bytes_stdio("other/not-yet-created", "new")) return 3;
    } else {
        return 78;
    }
    printf("PASS open-write %s\n", mode);
    return 0;
}
