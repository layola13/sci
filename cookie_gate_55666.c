/* muse 55666 native cookie double-side gate probe.
 * Usage: check <mode>   (cwd = fixture root, policy via env)
 * Fixture (built by cookie_probe_55666.py, fresh per mode):
 *   grant/cookies.txt  valid netscape file
 *   grant/exact.txt    valid netscape file
 *   grant/sub/         dir
 *   grant/linkdir -> ../outside
 *   grant/leaf_link -> ../outside/secret.txt
 *   grant/write_link -> ../outside/target.txt (content ORIGINAL)
 *   outside/secret.txt valid netscape file
 *   outside/target.txt ORIGINAL
 * Prints PASS/FAIL per case; exit nonzero on any failure.
 * Denial must be 10 (SA_STD_ERR_PERMISSION_DENIED) on both sides. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "sa_std.h"

static int failures = 0;
static int total = 0;
static const char *mode;

static void expect_rc(const char *label, int32_t got, int32_t want) {
    total++;
    if (got == want) {
        printf("PASS native %s %s rc=%d\n", mode, label, got);
    } else {
        printf("FAIL native %s %s rc=%d want=%d\n", mode, label, got, want);
        failures++;
    }
}
static void expect_true(const char *label, int cond) {
    total++;
    if (cond) {
        printf("PASS native %s %s\n", mode, label);
    } else {
        printf("FAIL native %s %s\n", mode, label);
        failures++;
    }
}

static char rootbuf[4096];
static const char *abs_path(const char *rel) {
    static char buf[8192];
    snprintf(buf, sizeof(buf), "%s/%s", rootbuf, rel);
    return buf;
}
static int32_t do_load(const char *rel, uint64_t *loaded) {
    const char *path = abs_path(rel);
    uint64_t jar = sa_cookie_jar_new();
    *loaded = 999;
    int32_t rc = sa_cookie_jar_load(jar, (const uint8_t *)path, strlen(path), loaded);
    sa_cookie_jar_free(jar);
    return rc;
}
static int32_t do_save(const char *rel) {
    const char *path = abs_path(rel);
    uint64_t jar = sa_cookie_jar_new();
    uint32_t result = 0;
    const char *url = "http://example.com/";
    const char *sc = "sid=abc; Domain=example.com; Path=/";
    sa_cookie_jar_store(jar, (const uint8_t *)url, strlen(url),
                        (const uint8_t *)sc, strlen(sc), 1000, &result);
    int32_t rc = sa_cookie_jar_save(jar, (const uint8_t *)path, strlen(path));
    sa_cookie_jar_free(jar);
    return rc;
}
static int file_contains(const char *path, const char *needle) {
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    char buf[8192];
    size_t n = fread(buf, 1, sizeof(buf) - 1, f);
    fclose(f);
    buf[n] = 0;
    return strstr(buf, needle) != NULL;
}

int main(int argc, char **argv) {
    if (argc < 3) return 64;
    mode = argv[1];
    snprintf(rootbuf, sizeof(rootbuf), "%s", argv[2]);
    uint64_t loaded = 0;
    int deny_all = !strcmp(mode, "legacy") || !strcmp(mode, "deny") || !strcmp(mode, "ask");
    int allow_all = !strcmp(mode, "allow") || !strcmp(mode, "audit") || !strcmp(mode, "allow-all");

    if (deny_all) {
        expect_rc("load-grant", do_load("grant/cookies.txt", &loaded), 10);
        expect_true("load-grant-loaded0", loaded == 0);
        expect_rc("save-grant-new", do_save("grant/new.txt"), 10);
        expect_true("save-grant-new-absent", access("grant/new.txt", F_OK) != 0);
        expect_rc("load-outside", do_load("outside/secret.txt", &loaded), 10);
        expect_rc("save-outside-new", do_save("outside/new.txt"), 10);
        expect_true("save-outside-new-absent", access("outside/new.txt", F_OK) != 0);
    } else if (allow_all) {
        expect_rc("load-grant", do_load("grant/cookies.txt", &loaded), 0);
        expect_true("load-grant-loaded1", loaded == 1);
        expect_rc("load-leaf-link", do_load("grant/leaf_link", &loaded), 0);
        expect_rc("save-grant-new", do_save("grant/new.txt"), 0);
        expect_true("save-grant-new-exists", file_contains("grant/new.txt", "sid"));
        expect_rc("save-write-link", do_save("grant/write_link"), 0);
        expect_true("save-write-link-followed", file_contains("outside/target.txt", "sid"));
        expect_rc("load-missing", do_load("grant/missing.txt", &loaded), 6);
    } else if (!strcmp(mode, "allow-list")) {
        expect_rc("load-grant", do_load("grant/cookies.txt", &loaded), 0);
        expect_true("load-grant-loaded1", loaded == 1);
        expect_rc("load-sub-missing-io", do_load("grant/sub/missing.txt", &loaded), 6);
        expect_rc("load-linkdir-escape", do_load("grant/linkdir/secret.txt", &loaded), 10);
        expect_rc("load-leaf-link", do_load("grant/leaf_link", &loaded), 10);
        expect_rc("load-outside", do_load("outside/secret.txt", &loaded), 10);
        expect_rc("save-grant-new", do_save("grant/new.txt"), 0);
        expect_true("save-grant-new-exists", file_contains("grant/new.txt", "sid"));
        expect_rc("save-sub-new", do_save("grant/sub/new.txt"), 0);
        expect_rc("save-linkdir-escape", do_save("grant/linkdir/new.txt"), 10);
        expect_true("save-linkdir-absent", access("outside/new.txt", F_OK) != 0);
        expect_rc("save-write-link", do_save("grant/write_link"), 10);
        expect_true("save-write-link-unchanged", file_contains("outside/target.txt", "ORIGINAL"));
        expect_rc("save-outside-new", do_save("outside/new2.txt"), 10);
        expect_true("save-outside-absent", access("outside/new2.txt", F_OK) != 0);
        expect_rc("save-grant-existing", do_save("grant/cookies.txt"), 0);
    } else if (!strcmp(mode, "exact")) {
        expect_rc("load-exact", do_load("grant/exact.txt", &loaded), 0);
        expect_rc("load-grant-other", do_load("grant/cookies.txt", &loaded), 10);
        expect_rc("save-exact", do_save("grant/exact.txt"), 0);
        expect_rc("save-grant-other", do_save("grant/other.txt"), 10);
        expect_true("save-grant-other-absent", access("grant/other.txt", F_OK) != 0);
    } else if (!strcmp(mode, "read-only")) {
        expect_rc("load-grant", do_load("grant/cookies.txt", &loaded), 0);
        expect_rc("save-grant-new", do_save("grant/new.txt"), 10);
        expect_true("save-grant-new-absent", access("grant/new.txt", F_OK) != 0);
    } else if (!strcmp(mode, "write-only")) {
        expect_rc("load-grant", do_load("grant/cookies.txt", &loaded), 10);
        expect_rc("save-grant-new", do_save("grant/new.txt"), 0);
        expect_true("save-grant-new-exists", file_contains("grant/new.txt", "sid"));
    } else {
        fprintf(stderr, "unknown mode %s\n", mode);
        return 64;
    }
    printf("native %s %d/%d fails=%d\n", mode, total - failures, total, failures);
    return failures ? 1 : 0;
}
