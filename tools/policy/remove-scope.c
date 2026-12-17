/* Each process runs in a fresh, test-owned directory; no operator files. */
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "sa_std.h"

/* The public header documents 10 as PERMISSION_DENIED without
   defining it; keep the fixture self-contained. */
#ifndef SA_STD_ERR_PERMISSION_DENIED
#define SA_STD_ERR_PERMISSION_DENIED 10
#endif

typedef int32_t (*remove_fn)(const uint8_t *, uint64_t);
static int present(const char *path) {
    if (access(path, F_OK) == 0) return 1;
    return errno == ENOENT ? 0 : -1;
}
static int item(const char *mode, const char *api, remove_fn f,
                const char *path, const char *physical, int allowed) {
    if (present(physical) != 1) return 1;
    int rc = f((const uint8_t *)path, strlen(path));
    int want = allowed ? SA_STD_OK : SA_STD_ERR_PERMISSION_DENIED;
    int still_here = present(physical);
    if (rc != want || still_here != !allowed) {
        fprintf(stderr, "%s/%s: rc %d (want %d), exists %d (%s)\n",
                mode, api, rc, want, still_here, physical);
        return 1;
    }
    printf("PASS %s %s\n", mode, api);
    return 0;
}
int main(int argc, char **argv) {
    if (argc != 2) return 2;
    const char *mode = argv[1];
    const int ambient = !strcmp(mode, "trusted") || !strcmp(mode, "managed-all");
    const int scoped = !strcmp(mode, "scoped");
    const int single = ambient || scoped;
    /* Normal host-side rename before touching the scoped grant. Its directory
       descriptor remains valid and must still address the same private root. */
    if (scoped && rename("approved", "archived")) return 3;
    const char *physical = scoped ? "archived" : "approved";
    char path[80];
#define IN_ROOT(API, FN, TAIL, ALLOW) do { \
    snprintf(path, sizeof path, "%s/%s", physical, TAIL); \
    if (item(mode, API, FN, "approved/" TAIL, path, ALLOW)) return 4; \
} while (0)
    IN_ROOT("file", sa_std_fs_remove, "first", single);
    IN_ROOT("nested-file-alias", sa_fs_remove_file, "child/second", single);
    IN_ROOT("empty-dir", sa_fs_remove_dir, "empty", single);
    /* Descriptor-based recursive walk (scoped grant): a descendant
       tree under the write grant is removed bottom-up beneath the
       pinned grant fd. */
    IN_ROOT("recursive-dir", sa_fs_remove_dir_all, "tree-a", single);
    IN_ROOT("recursive-path", sa_fs_remove_path, "tree-b", single);
    IN_ROOT("recursive-empty-tree", sa_fs_remove_dir_all, "empty-tree", single);
    IN_ROOT("recursive-file-leaf", sa_fs_remove_path, "file-leaf", single);
    /* A symlink inside the tree is unlinked as a link; its outside
       target is never followed or removed. */
    IN_ROOT("recursive-link-tree", sa_fs_remove_path, "link-tree", single);
    if (present("other/keep") != 1) return 8;
    printf("PASS %s recursive-link-target-preserved\n", mode);
    if (item(mode, "other-file", sa_std_fs_remove, "other/keep", "other/keep", ambient)) return 5;
    if (item(mode, "recursive-outside", sa_fs_remove_dir_all,
             "other/outside-tree", "other/outside-tree", ambient)) return 9;
    /* An explicit grant on one regular file is not a grant on its parent. */
    if (item(mode, "exact-file", sa_fs_remove_file, "single", "single", ambient)) return 6;
    if (scoped) {
        const char *root = "approved";
        if (sa_fs_remove_dir((const uint8_t *)root, strlen(root)) != SA_STD_ERR_PERMISSION_DENIED ||
            present("archived") != 1 || present("archived/sentinel") != 1)
            return 7;
        puts("PASS scoped grant-root-preserved");
        /* The grant root itself is never recursively unlinked, and
           dotdot forms cannot carry the walk out of the grant. */
        if (sa_fs_remove_dir_all((const uint8_t *)root, strlen(root)) != SA_STD_ERR_PERMISSION_DENIED ||
            present("archived") != 1 || present("archived/sentinel") != 1)
            return 10;
        puts("PASS scoped recursive-grant-root-denied");
        const char *escape = "approved/../other/outside-tree";
        if (sa_fs_remove_dir_all((const uint8_t *)escape, strlen(escape)) != SA_STD_ERR_PERMISSION_DENIED ||
            present("other/outside-tree/keep") != 1)
            return 11;
        puts("PASS scoped recursive-dotdot-escape-denied");
        /* An exact-file grant confers no recursive authority over
           its parent directory. */
        const char *dot = ".";
        if (sa_fs_remove_dir_all((const uint8_t *)dot, strlen(dot)) != SA_STD_ERR_PERMISSION_DENIED ||
            present("single") != 1 || present("archived/sentinel") != 1)
            return 12;
        puts("PASS scoped recursive-exact-parent-denied");
    }
    return 0;
}
