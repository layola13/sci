/* Independent B-package fixture for sa_fs_file_create (Linux C ABI).
 *
 * Rule source (settled only): docs/host-authority.md RT-01 policy gate and
 * tools/policy/surface-ledger.tsv line 122 (unreviewed) for
 * sa_fs_file_create. The entrypoint is status-only by construction
 * (W1-DEF-FS-CREATE in src/runtime/sa_std/fs.zig): it delegates to the
 * gated sa_std_fs_open_write(truncate=1) and closes the handle, so its
 * deny/allow behaviour is settled by that gate. Three arms, each in its
 * own process:
 *   none / deny    - no policy context / explicit fs deny: create is
 *                    denied, the permission error is returned; the denial
 *                    creates nothing and truncates nothing: existing bytes
 *                    intact, absent target stays absent.
 *   managed/trusted - managed fs allow / explicitly trusted host: create
 *                    succeeds; an absent target is created empty, an
 *                    existing file is truncated to zero; creating the same
 *                    file twice stays OK and empty; the file is closed on
 *                    return (no handle is handed out): it re-opens for
 *                    reading and reads zero bytes.
 *   missing-object - managed fs allow, target absent: createFile semantics,
 *                    create succeeds (NOT a NOT_FOUND case, unlike
 *                    open_read); the new file is empty; a later create of
 *                    the same file stays OK and empty.
 * Scoped allow-list semantics are NOT asserted here: the ledger records
 * the sibling open_read as policy-only, not object-bound, and this entry
 * is unreviewed, so a scoped grant stays unreviewed for this entrypoint.
 * Only self-created ordinary files in a fresh private directory are used;
 * no operator files, no credentials.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "sa_std.h"

static int expect_create(const char *path, int want_rc) {
    int rc = sa_fs_file_create((const uint8_t *)path, strlen(path));
    if (rc != want_rc) {
        fprintf(stderr, "file_create %s: rc %d, want %d\n", path, rc, want_rc);
        return 1;
    }
    return 0;
}

/* The created file re-opens through the read entrypoint and reads zero
 * bytes: it exists, is empty, and was closed on return. */
static int expect_read_zero(const char *path) {
    uint64_t handle = 999;
    int rc = sa_std_fs_open_read((const uint8_t *)path, strlen(path), &handle);
    if (rc != SA_STD_OK || handle == 0) {
        fprintf(stderr, "read_zero %s: open rc %d handle %llu\n",
                path, rc, (unsigned long long)handle);
        return 1;
    }
    uint8_t buf[64];
    uint64_t n = 999;
    rc = sa_std_read(handle, buf, sizeof buf, &n);
    if (rc != SA_STD_OK || n != 0) {
        fprintf(stderr, "read_zero %s: rc %d n %llu want 0\n",
                path, rc, (unsigned long long)n);
        (void)sa_std_close(handle);
        return 1;
    }
    if (sa_std_close(handle) != SA_STD_OK) {
        fprintf(stderr, "read_zero %s: close failed\n", path);
        return 1;
    }
    return 0;
}

/* Host-side check that the fixture file exists and holds zero bytes. */
static int expect_empty_stdio(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        fprintf(stderr, "stdio %s: cannot open\n", path);
        return 1;
    }
    if (fseek(f, 0, SEEK_END) != 0) {
        fprintf(stderr, "stdio %s: cannot seek\n", path);
        fclose(f);
        return 1;
    }
    long size = ftell(f);
    fclose(f);
    if (size != 0) {
        fprintf(stderr, "stdio %s: size %ld, want 0\n", path, size);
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
        if (expect_create("approved/note", SA_STD_ERR_PERMISSION_DENIED)) return 1;
        if (expect_create("approved/newfile", SA_STD_ERR_PERMISSION_DENIED)) return 1;
        if (expect_create("other/note", SA_STD_ERR_PERMISSION_DENIED)) return 1;
        /* A denied create creates nothing and truncates nothing. */
        if (expect_create("approved/note", SA_STD_ERR_PERMISSION_DENIED)) return 1;
        if (expect_bytes_stdio("approved/note", "alpha")) return 1;
        if (expect_bytes_stdio("other/note", "beta")) return 1;
        if (expect_absent_stdio("approved/newfile")) return 1;
    } else if (!strcmp(mode, "managed") || !strcmp(mode, "trusted")) {
        /* Existing file is truncated to zero; absent target is created empty. */
        if (expect_create("approved/note", SA_STD_OK)) return 2;
        if (expect_empty_stdio("approved/note")) return 2;
        if (expect_create("approved/newfile", SA_STD_OK)) return 2;
        if (expect_empty_stdio("approved/newfile")) return 2;
        /* Creating the same file twice stays OK and empty. */
        if (expect_create("approved/note", SA_STD_OK)) return 2;
        if (expect_empty_stdio("approved/note")) return 2;
        /* No handle is handed out: the file re-opens and reads zero bytes. */
        if (expect_read_zero("approved/note")) return 2;
        if (expect_create("other/note", SA_STD_OK)) return 2;
        if (expect_empty_stdio("other/note")) return 2;
    } else if (!strcmp(mode, "missing-object")) {
        /* createFile semantics: a missing target is created, not NOT_FOUND. */
        if (expect_create("approved/not-yet-created", SA_STD_OK)) return 3;
        if (expect_empty_stdio("approved/not-yet-created")) return 3;
        if (expect_create("other/not-yet-created", SA_STD_OK)) return 3;
        if (expect_empty_stdio("other/not-yet-created")) return 3;
        /* A created file stays empty when created again. */
        if (expect_create("approved/not-yet-created", SA_STD_OK)) return 3;
        if (expect_empty_stdio("approved/not-yet-created")) return 3;
        if (expect_read_zero("approved/not-yet-created")) return 3;
    } else {
        return 78;
    }
    printf("PASS file-create %s\n", mode);
    return 0;
}
