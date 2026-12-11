/* Acceptance probe: the nine fs mutation/open entrypoints must honour the
 * existing central policy gate (policyAllows, the same gate
 * sa_std_fs_open_read / sa_std_fs_open_write already use).
 *
 * Covered: sa_fs_file_open, sa_std_fs_open_options,
 * sa_std_fs_open_create_excl, sa_fs_write_file, sa_fs_rename,
 * sa_fs_mkdir_p (the ledger's mkdir entry; there is no sa_fs_mkdir
 * symbol), sa_fs_hard_link (the ledger's link entry; there is no
 * sa_fs_link symbol), sa_fs_chown, sa_fs_mkfifo.
 *
 * Each process runs in a fresh, test-owned directory; no operator files.
 * Deny arms require rc == SA_STD_ERR_PERMISSION_DENIED (10), out handles
 * cleared to 0, and no side effect (no file/dir/fifo/link created, no
 * content or ownership change, rename source intact). Allow arms require
 * rc == SA_STD_OK and the effect to happen. Modes: missing (no policy),
 * denied (fs deny), read-only (allow-list read only), scoped (allow-list
 * write only), managed-all (fs allow), trusted (SA_POLICY_ALLOW_ALL=1).
 *
 * Existing policy semantics, not this probe's invention: under an
 * allow-list, a read request checks only the read list and a write
 * request only the write list, so a write-only grant does not authorize
 * a read-only open (see sa_policy.zig decide()).
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#include "sa_std.h"

#define U(S) (const uint8_t *)(S), strlen(S)

static int failures = 0;
static const char *mode;

static int present(const char *path) {
    struct stat st;
    return stat(path, &st) == 0;
}

static int is_fifo(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 && S_ISFIFO(st.st_mode);
}

static int read_all(const char *path, char *buf, size_t cap) {
    FILE *f = fopen(path, "rb");
    if (!f) return -1;
    size_t n = fread(buf, 1, cap - 1, f);
    fclose(f);
    buf[n] = '\0';
    return (int)n;
}

static void expect(const char *api, int ok, const char *detail) {
    if (ok) {
        printf("PASS %s %s\n", mode, api);
    } else {
        fprintf(stderr, "FAIL %s %s: %s\n", mode, api, detail);
        failures++;
    }
}

/* allowed: 1 means this mode must allow the call, 0 means it must deny. */
static void check_open_options(const char *api, const char *path, uint32_t flags,
                               int allowed, int is_create) {
    uint64_t handle = 999;
    int rc = sa_std_fs_open_options(U(path), flags, 0666, 0, &handle);
    if (allowed) {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d handle %llu", rc,
                 (unsigned long long)handle);
        expect(api, rc == SA_STD_OK && handle != 0, detail);
        if (rc == SA_STD_OK && handle != 0) sa_std_close(handle);
        if (is_create) expect(api, present(path), "file not created");
    } else {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d handle %llu (want denied, handle 0)",
                 rc, (unsigned long long)handle);
        expect(api, rc == SA_STD_ERR_PERMISSION_DENIED && handle == 0, detail);
        if (is_create) expect(api, !present(path), "denied call created the file");
    }
}

static void check_file_open(const char *api, const char *path, uint32_t flags,
                            int allowed, int is_create) {
    int rc = sa_fs_file_open(U(path), flags);
    if (allowed) {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d", rc);
        expect(api, rc > 0, detail);
        if (rc > 0) sa_std_close((uint64_t)rc);
        if (is_create) expect(api, present(path), "file not created");
    } else {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d (want denied)", rc);
        expect(api, rc == SA_STD_ERR_PERMISSION_DENIED, detail);
        if (is_create) expect(api, !present(path), "denied call created the file");
    }
}

static void check_create_excl(const char *api, const char *path, int allowed) {
    uint64_t handle = 999;
    int rc = sa_std_fs_open_create_excl(U(path), &handle);
    if (allowed) {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d handle %llu", rc,
                 (unsigned long long)handle);
        expect(api, rc == SA_STD_OK && handle != 0, detail);
        if (rc == SA_STD_OK && handle != 0) sa_std_close(handle);
        expect(api, present(path), "file not created");
    } else {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d handle %llu (want denied, handle 0)",
                 rc, (unsigned long long)handle);
        expect(api, rc == SA_STD_ERR_PERMISSION_DENIED && handle == 0, detail);
        expect(api, !present(path), "denied call created the file");
    }
}

static void check_write_file(const char *api, const char *path, const char *bytes,
                             int allowed, const char *prior_content) {
    int rc = sa_fs_write_file(U(path), (const uint8_t *)bytes, strlen(bytes));
    char got[64];
    if (allowed) {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d", rc);
        expect(api, rc == SA_STD_OK, detail);
        expect(api, read_all(path, got, sizeof got) == (int)strlen(bytes) &&
               strcmp(got, bytes) == 0, "content mismatch after write");
    } else {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d (want denied)", rc);
        expect(api, rc == SA_STD_ERR_PERMISSION_DENIED, detail);
        if (prior_content) {
            expect(api, read_all(path, got, sizeof got) == (int)strlen(prior_content) &&
                   strcmp(got, prior_content) == 0, "denied write changed content");
        } else {
            expect(api, !present(path), "denied write created the file");
        }
    }
}

static void check_rename(const char *api, const char *from, const char *to,
                         int allowed) {
    int rc = sa_fs_rename(U(from), U(to));
    if (allowed) {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d", rc);
        expect(api, rc == SA_STD_OK, detail);
        expect(api, !present(from) && present(to), "rename did not move the file");
    } else {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d (want denied)", rc);
        expect(api, rc == SA_STD_ERR_PERMISSION_DENIED, detail);
        expect(api, present(from) && !present(to), "denied rename moved the file");
    }
}

static void check_mkdir_p(const char *api, const char *path, const char *parent,
                          int allowed) {
    int rc = sa_fs_mkdir_p(U(path));
    if (allowed) {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d", rc);
        expect(api, rc == SA_STD_OK && present(path), detail);
    } else {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d (want denied)", rc);
        expect(api, rc == SA_STD_ERR_PERMISSION_DENIED, detail);
        expect(api, !present(parent), "denied mkdir created directories");
    }
}

static void check_hard_link(const char *api, const char *from, const char *to,
                            int allowed) {
    int rc = sa_fs_hard_link(U(from), U(to));
    if (allowed) {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d", rc);
        expect(api, rc == SA_STD_OK && present(to), detail);
        char got[64];
        expect(api, read_all(to, got, sizeof got) == 9 &&
               strcmp(got, "seed-data") == 0, "link content mismatch");
    } else {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d (want denied)", rc);
        expect(api, rc == SA_STD_ERR_PERMISSION_DENIED, detail);
        expect(api, !present(to), "denied link created the link");
    }
}

static void check_chown(const char *api, const char *path, int allowed) {
    struct stat before;
    int have_before = stat(path, &before) == 0;
    int rc = sa_fs_chown(U(path), (uint32_t)getuid(), (uint32_t)getgid(), 1, 1);
    if (allowed) {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d", rc);
        expect(api, rc == SA_STD_OK, detail);
    } else {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d (want denied)", rc);
        expect(api, rc == SA_STD_ERR_PERMISSION_DENIED, detail);
        struct stat after;
        expect(api, have_before && stat(path, &after) == 0 &&
               after.st_uid == before.st_uid && after.st_gid == before.st_gid &&
               after.st_ctim.tv_sec == before.st_ctim.tv_sec &&
               after.st_ctim.tv_nsec == before.st_ctim.tv_nsec,
               "denied chown changed the file");
    }
}

static void check_mkfifo(const char *api, const char *path, int allowed) {
    int rc = sa_fs_mkfifo(U(path), 0600);
    if (allowed) {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d", rc);
        expect(api, rc == SA_STD_OK && is_fifo(path), detail);
    } else {
        char detail[128];
        snprintf(detail, sizeof detail, "rc %d (want denied)", rc);
        expect(api, rc == SA_STD_ERR_PERMISSION_DENIED, detail);
        expect(api, !present(path), "denied mkfifo created the fifo");
    }
}

int main(int argc, char **argv) {
    if (argc != 2) return 78;
    mode = argv[1];
    const int ambient = !strcmp(mode, "trusted") || !strcmp(mode, "managed-all");
    const int scoped = !strcmp(mode, "scoped");
    const int read_only = !strcmp(mode, "read-only");
    const int allow_write = ambient || scoped; /* write ops under approved/ */
    const int allow_read = ambient || read_only;

    /* Read-only opens of an existing granted file: allowed under a read
     * grant, denied under a write-only grant (existing policy semantics)
     * and under missing/denied. */
    check_file_open("file-open-ro", "approved/seed", 1, allow_read, 0);
    check_open_options("open-options-ro", "approved/seed", 1, allow_read, 0);
    /* Read-write opens that create: write-gated. */
    check_file_open("file-open-rw", "approved/fo", 1 | 2 | 4, allow_write, 1);
    check_open_options("open-options-rw", "approved/oo", 1 | 2 | 4, allow_write, 1);
    check_create_excl("open-create-excl", "approved/excl", allow_write);
    /* Write to a new file, then overwrite a pre-existing file. */
    check_write_file("write-file-new", "approved/wf", "hello", allow_write, NULL);
    check_write_file("write-file-overwrite", "approved/wf-target", "CHANGED",
                     allow_write, "ORIGINAL");
    /* Rename, mkdir -p, hard link, chown, mkfifo. */
    check_hard_link("hard-link", "approved/seed", "approved/seed-link", allow_write);
    check_rename("rename", "approved/orig", "approved/orig-moved", allow_write);
    check_mkdir_p("mkdir-p", "approved/newdir/sub", "approved/newdir", allow_write);
    check_chown("chown", "approved/seed", allow_write);
    check_mkfifo("mkfifo", "approved/fifo", allow_write);
    /* Out-of-grant write: only the ambient modes may touch other/. */
    check_write_file("write-file-other", "other/wf", "hello", ambient, NULL);

    if (failures) {
        fprintf(stderr, "FAIL %s: %d check(s) failed\n", mode, failures);
        return 1;
    }
    printf("PASS fs-mutation-gate %s\n", mode);
    return 0;
}
