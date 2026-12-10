/* Independent B-package gap probe for sa_fs_read_file + sa_fs_write_file
 * (Linux C ABI).
 *
 * Rule sources (settled only): tools/policy/surface-ledger.tsv line 184
 * (sa_fs_read_file, brokered-exact-read-tested, content-scope.py) and
 * line 201 (sa_fs_write_file, unreviewed). First-hand reading:
 *   - sa_fs_read_file (src/runtime/sa_std/fs.zig:205) calls pathBytes
 *     then std_fs.readWholeFile (std_fs.zig:96), which calls
 *     fsPathContext(path, false) (std_fs.zig:86-94): gateInContext
 *     (sa_policy.zig:514) -> decide (sa_policy.zig:199): fs mode deny
 *     is .deny for any fs resource, so the gate returns false and the
 *     call fails with error.PolicyDenied -> SA_STD_ERR_PERMISSION_DENIED
 *     (core_misc.zig:101). Under allow/audit the same helper opens the
 *     file directly and reads with readToEndAlloc capped at max_bytes;
 *     a file larger than max_bytes is TRUNCATED (StreamTooLong, code 9),
 *     not silently cut. The read side IS gated at the callee, not in
 *     therefore expects PERMISSION_DENIED, i.e. NO gap on the read side.
 *     The returned handle is a registered buffer: content via
 *     sa_fs_read_buffer_data / sa_fs_read_buffer_len, released via
 *     sa_fs_read_buffer_free (= sa_std_close, fs.zig:261-263).
 *   - sa_fs_write_file (src/runtime/sa_std/fs.zig:228) calls pathBytes
 *     then constBytes then sio.cwd().createFile(path, .{ .read = true,
 *     .truncate = true }) then writeAll. No fsPathContext anywhere on
 *     this path, and sa_io.zig forwards Dir.createFile straight to
 *     std.Io with no policy reference. The write side is UNGATED: the
 *     deny arm expects SA_STD_OK with the bytes landed on disk, i.e.
 *     GAP-CONFIRMED. No gate is added here; the gap is only recorded.
 *   - Control: sa_std_fs_open_write under none/deny is
 *     PERMISSION_DENIED (same gate as the seek fixture), showing the
 *     gate works for handle-based open while the path-based write
 *     bypasses it. Five arms, each in its own process:
 *   none / deny    - no policy context / explicit fs deny: open_write
 *                    denied with the permission error and the handle
 *                    stays zero; read_file of an existing file AND of
 *                    an absent file are both PERMISSION_DENIED (the
 *                    gate fails before any open, so no NOT_FOUND);
 *                    write_file SUCCEEDS on both targets and the bytes
 *                    land (GAP-CONFIRMED); the other fixture file is
 *                    untouched.
 *   managed/trusted - managed fs allow / explicitly trusted host:
 *                    read_file cap 64 gives "alpha-beta" (len 10);
 *                    read_file cap 10 gives the same (cap == size);
 *                    read_file cap 9 and cap 4 are TRUNCATED (the cap
 *                    is a limit, not a silent cut); write_file
 *                    "0123456789" lands and read_file reads it back; a
 *                    shorter write_file truncates ("xy"); the other
 *                    fixture file is untouched.
 *   missing-object - managed fs allow, target absent: read_file is
 *                    NOT_FOUND; write_file creates the file
 *                    (createFile semantics) and read_file reads it back
 *                    as "fresh".
 * NOT covered here: sa_fs_read_file_base64 / write_file_base64 (same
 * shape, separate ledger lines 185/202); sa_fs_read_to_string (line
 * 186, utf8 validation arm); cap 0 reads (StreamTooLong boundary
 * unverified); scoped allow-list semantics for the read gate
 * (unreviewed by design; the read entry is recorded
 * brokered-exact-read-tested, the write entry unreviewed).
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

/* Read a whole file through sa_fs_read_file and compare with want. */
static int expect_read_file(const char *path, uint64_t cap, int want_status, const char *want, uint64_t want_n) {
    sa_std_fallible_u64 r = sa_fs_read_file((const uint8_t *)path, strlen(path), cap);
    if (r.status != want_status) {
        fprintf(stderr, "read_file %s cap %llu: status %d, want %d\n",
                path, (unsigned long long)cap, r.status, want_status);
        return 1;
    }
    if (want_status != SA_STD_OK) {
        if (r.value != 0) {
            fprintf(stderr, "read_file %s: failed status %d but handle %llu, want 0\n",
                    path, r.status, (unsigned long long)r.value);
            return 1;
        }
        return 0;
    }
    if (r.value == 0) {
        fprintf(stderr, "read_file %s: ok but handle is zero\n", path);
        return 1;
    }
    uint64_t len = sa_fs_read_buffer_len(r.value);
    if (len != want_n) {
        fprintf(stderr, "read_file %s: len %llu, want %llu\n",
                path, (unsigned long long)len, (unsigned long long)want_n);
        sa_fs_read_buffer_free(r.value);
        return 1;
    }
    const uint8_t *data = sa_fs_read_buffer_data(r.value);
    if (want_n > 0 && (data == NULL || memcmp(data, want, (size_t)want_n) != 0)) {
        fprintf(stderr, "read_file %s: bytes mismatch\n", path);
        sa_fs_read_buffer_free(r.value);
        return 1;
    }
    if (sa_fs_read_buffer_free(r.value) != SA_STD_OK) {
        fprintf(stderr, "read_file %s: buffer free failed\n", path);
        return 1;
    }
    return 0;
}

static int expect_write_file(const char *path, const char *data, uint64_t len, int want_rc) {
    int rc = sa_fs_write_file((const uint8_t *)path, strlen(path), (const uint8_t *)data, len);
    if (rc != want_rc) {
        fprintf(stderr, "write_file %s len %llu: rc %d, want %d\n",
                path, (unsigned long long)len, rc, want_rc);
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

int main(int argc, char **argv) {
    if (argc != 2) return 78;
    const char *mode = argv[1];
    uint64_t handle = 0;
    if (!strcmp(mode, "none") || !strcmp(mode, "deny")) {
        /* Gated control: handle-based open is denied. */
        if (expect_open_write("approved/note", 1, SA_STD_ERR_PERMISSION_DENIED, &handle)) return 1;
        /* Read side is gated at the callee: denied before any open. */
        if (expect_read_file("approved/note", 64, SA_STD_ERR_PERMISSION_DENIED, NULL, 0)) return 1;
        if (expect_read_file("approved/not-yet-created", 64, SA_STD_ERR_PERMISSION_DENIED, NULL, 0)) return 1;
        /* Write side is ungated: succeeds under deny -> GAP-CONFIRMED. */
        if (expect_write_file("approved/note", "GAP", 3, SA_STD_OK)) return 1;
        if (expect_write_file("approved/not-yet-created", "NEW", 3, SA_STD_OK)) return 1;
        if (expect_bytes_stdio("approved/note", "GAP")) return 1;
        if (expect_bytes_stdio("approved/not-yet-created", "NEW")) return 1;
        if (expect_bytes_stdio("other/note", "gamma-delta")) return 1;
    } else if (!strcmp(mode, "managed") || !strcmp(mode, "trusted")) {
        /* All five arms share one directory: the none/deny arms already
         * overwrote approved/note with "GAP" via the ungated write, so
         * re-establish "alpha-beta" here with write_file first. */
        if (expect_write_file("approved/note", "alpha-beta", 10, SA_STD_OK)) return 2;
        if (expect_read_file("approved/note", 64, SA_STD_OK, "alpha-beta", 10)) return 2;
        if (expect_read_file("approved/note", 10, SA_STD_OK, "alpha-beta", 10)) return 2;
        if (expect_read_file("approved/note", 9, SA_STD_ERR_TRUNCATED, NULL, 0)) return 2;
        if (expect_read_file("approved/note", 4, SA_STD_ERR_TRUNCATED, NULL, 0)) return 2;
        if (expect_write_file("approved/note", "0123456789", 10, SA_STD_OK)) return 2;
        if (expect_read_file("approved/note", 64, SA_STD_OK, "0123456789", 10)) return 2;
        /* A shorter write truncates (createFile truncate=true). */
        if (expect_write_file("approved/note", "xy", 2, SA_STD_OK)) return 2;
        if (expect_read_file("approved/note", 64, SA_STD_OK, "xy", 2)) return 2;
        if (expect_bytes_stdio("approved/note", "xy")) return 2;
        if (expect_bytes_stdio("other/note", "gamma-delta")) return 2;
    } else if (!strcmp(mode, "missing-object")) {
        /* Managed allow, target absent: read is NOT_FOUND, write creates.
         * Uses its own name: the none/deny arms already created
         * approved/not-yet-created. */
        if (expect_read_file("approved/still-absent", 64, SA_STD_ERR_NOT_FOUND, NULL, 0)) return 3;
        if (expect_write_file("approved/still-absent", "fresh", 5, SA_STD_OK)) return 3;
        if (expect_read_file("approved/still-absent", 64, SA_STD_OK, "fresh", 5)) return 3;
        if (expect_bytes_stdio("approved/still-absent", "fresh")) return 3;
    } else {
        return 78;
    }
    printf("PASS file-read-write %s\n", mode);
    return 0;
}
