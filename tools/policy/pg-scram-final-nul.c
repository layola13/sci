// Acceptance probe client: SCRAM server-final verification and NUL
// injection rejection in sa_pg_connect. Driven by
// pg-scram-final-nul.sh, which runs a fake SCRAM server per case.
//
// Usage: pg-scram-final-nul CASE PORT
//   good|bad|skip|trailing  normal credentials, server varies final
//   nul-user|nul-db|nul-pass embedded NUL must fail ERR_INVALID (1)
//                            before any connection is made
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern int32_t sa_pg_connect(const char *, uint64_t, uint32_t, const char *,
                             uint64_t, const char *, uint64_t, const char *,
                             uint64_t, uint32_t, uint32_t, uint64_t *);
extern int32_t sa_pg_close(uint64_t);
extern int32_t sa_pg_exec(uint64_t, const char *, uint64_t);
extern int32_t sa_pg_prepare(uint64_t, const char *, uint64_t, uint64_t *);

int main(int argc, char **argv) {
    if (argc != 3) return 64;
    const char *kase = argv[1];
    uint32_t port = (uint32_t)atoi(argv[2]);
    const char *user = "kit";
    uint64_t user_len = 3;
    const char *pass = "secret";
    uint64_t pass_len = 6;
    const char *db = "db";
    uint64_t db_len = 2;
    static const char nul_user[] = "kit\0options=-csearch_path=evil";
    static const char nul_db[] = "db\0user=postgres";
    static const char nul_pass[] = "sec\0ret";
    if (strcmp(kase, "nul-user") == 0) { user = nul_user; user_len = sizeof nul_user - 1; }
    if (strcmp(kase, "nul-db") == 0) { db = nul_db; db_len = sizeof nul_db - 1; }
    if (strcmp(kase, "nul-pass") == 0) { pass = nul_pass; pass_len = sizeof nul_pass - 1; }
    uint64_t handle = 0;
    int32_t rc = sa_pg_connect("127.0.0.1", 9, port, user, user_len, pass,
                               pass_len, db, db_len, 3000, 0, &handle);
    if (rc == 0 && strcmp(kase, "sql-nul") == 0) {
        static const char bad_sql[] = "SELECT 1\0; DROP TABLE t";
        int32_t erc = sa_pg_exec(handle, bad_sql, sizeof bad_sql - 1);
        uint64_t stmt = 0;
        int32_t prc = sa_pg_prepare(handle, bad_sql, sizeof bad_sql - 1, &stmt);
        printf("exec_rc=%d prepare_rc=%d\n", erc, prc);
        rc = (erc == 1 && prc == 1) ? 0 : 99;
    }
    if (handle) sa_pg_close(handle);
    printf("%s rc=%d\n", kase, rc);
    return 0;
}
