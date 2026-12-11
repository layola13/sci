// Probe: sa_mysql_connect rejects NUL in user/database before dialing.
// Usage: mysql-nul-gate <port> <good|nul-user|nul-db>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
extern int sa_mysql_connect(const char*, uint64_t, uint32_t, const char*, uint64_t,
                            const char*, uint64_t, const char*, uint64_t, uint64_t*);
extern int sa_mysql_close(uint64_t);
int main(int argc, char** argv) {
    if (argc < 3) return 99;
    int port = 0; for (const char* p = argv[1]; *p; p++) port = port * 10 + (*p - '0');
    const char* mode = argv[2];
    const char* user = "alice"; uint64_t ulen = 5;
    const char* db = "app"; uint64_t dlen = 3;
    static const char bad_user[] = "al\0ice";
    static const char bad_db[] = "ap\0p";
    if (!strcmp(mode, "nul-user")) { user = bad_user; ulen = 6; }
    if (!strcmp(mode, "nul-db")) { db = bad_db; dlen = 4; }
    uint64_t conn = 0;
    int rc = sa_mysql_connect("127.0.0.1", 9, (uint32_t)port, user, ulen,
                              "secret", 6, db, dlen, &conn);
    printf("rc=%d conn=%llu\n", rc, (unsigned long long)conn);
    if (conn) sa_mysql_close(conn);
    return 0;
}
