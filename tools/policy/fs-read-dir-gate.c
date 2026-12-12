/* Acceptance probe: directory listing must honour the existing central
 * policy gate (policyAllows, the same gate sa_std_fs_open_read and the
 * fs read_to_string path already use). muse 49416.
 *
 * Covered: sa_fs_read_dir_entries and sa_fs_read_dir_json (the two
 * listing entrypoints; sa_std_fs_read_dir_entries /
 * sa_std_fs_read_dir_json delegate to them and clear the out handle
 * before forwarding the status, so they inherit the gate -- probed
 * here too for the out-handle-cleared contract).
 *
 * Each process runs in a fresh, test-owned directory; no operator
 * files. Deny arms require status == SA_STD_ERR_PERMISSION_DENIED
 * (10) and no handle; allow arms require status == SA_STD_OK and the
 * seeded entries visible. A nonexistent directory under an allow arm
 * must still report NOT_FOUND (3), unchanged by the gate. Modes:
 * missing (no policy), denied (fs deny), read-only (allow-list read
 * only), scoped (allow-list write only), managed-all (fs allow),
 * trusted (SA_POLICY_ALLOW_ALL=1).
 *
 * Existing policy semantics, not this probe's invention: under an
 * allow-list a read request checks only the read list, so a
 * write-only grant does not authorize listing (see sa_policy.zig
 * decide()). Listing is a read (write=false), matching open_read.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "sa_std.h"

#define U(S) (const uint8_t *)(S), strlen(S)

static int failures = 0;
static const char *mode;

static void expect(const char *api, int ok, const char *detail) {
    if (ok) {
        printf("PASS %s %s\n", mode, api);
    } else {
        fprintf(stderr, "FAIL %s %s: %s\n", mode, api, detail);
        failures++;
    }
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    mode = argv[1];
    int allow = strcmp(mode, "read-only") == 0 ||
                strcmp(mode, "managed-all") == 0 ||
                strcmp(mode, "trusted") == 0;
    char detail[128];

    /* sa_fs_read_dir_entries on the seeded approved/ directory. */
    sa_std_fallible_u64 r = sa_fs_read_dir_entries(U("approved"), 100);
    if (allow) {
        snprintf(detail, sizeof detail, "status=%d want 0", r.status);
        expect("read_dir_entries approved", r.status == 0, detail);
        if (r.status == 0) {
            uint64_t n = sa_fs_dir_entries_len(r.value);
            snprintf(detail, sizeof detail, "entries=%llu want 2",
                     (unsigned long long)n);
            expect("read_dir_entries count", n == 2, detail);
            sa_std_close(r.value);
        }
    } else {
        snprintf(detail, sizeof detail, "status=%d want 10", r.status);
        expect("read_dir_entries approved denied", r.status == 10, detail);
    }

    /* sa_fs_read_dir_json, same directory. */
    r = sa_fs_read_dir_json(U("approved"), 100);
    if (allow) {
        snprintf(detail, sizeof detail, "status=%d want 0", r.status);
        expect("read_dir_json approved", r.status == 0, detail);
        if (r.status == 0) {
            uint64_t n = sa_fs_dir_buffer_len(r.value);
            snprintf(detail, sizeof detail, "json_len=%llu want >0",
                     (unsigned long long)n);
            expect("read_dir_json nonempty", n > 0, detail);
            sa_std_close(r.value);
        }
    } else {
        snprintf(detail, sizeof detail, "status=%d want 10", r.status);
        expect("read_dir_json approved denied", r.status == 10, detail);
    }

    /* Delegating wrapper: out handle must be cleared on denial. */
    uint64_t handle = 999;
    int32_t rc = sa_std_fs_read_dir_entries(U("approved"), 100, &handle);
    if (allow) {
        snprintf(detail, sizeof detail, "rc=%d handle=%llu want 0/nonzero",
                 rc, (unsigned long long)handle);
        expect("std_read_dir_entries approved", rc == 0 && handle != 0,
               detail);
        if (rc == 0) sa_std_close(handle);
    } else {
        snprintf(detail, sizeof detail, "rc=%d handle=%llu want 10/0", rc,
                 (unsigned long long)handle);
        expect("std_read_dir_entries approved denied",
               rc == 10 && handle == 0, detail);
    }

    /* Nonexistent directory: allow arms keep NOT_FOUND (3); deny arms
     * are refused at the gate before the filesystem is touched. */
    r = sa_fs_read_dir_entries(U("approved/nope"), 100);
    if (allow) {
        snprintf(detail, sizeof detail, "status=%d want 3", r.status);
        expect("read_dir_entries missing-dir", r.status == 3, detail);
    } else {
        snprintf(detail, sizeof detail, "status=%d want 10", r.status);
        expect("read_dir_entries missing-dir denied", r.status == 10,
               detail);
    }

    if (failures) {
        fprintf(stderr, "%d failures in mode %s\n", failures, mode);
        return 1;
    }
    return 0;
}
