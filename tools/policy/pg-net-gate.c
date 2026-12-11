// Acceptance probe: sa_pg_connect must honour the host-authority net
// gate before dialing, so cleartext/md5/SCRAM credentials only go to
// a policy-admitted host:port. A fake PostgreSQL server on loopback
// speaks cleartext auth; the probe checks the connect status and
// whether the server saw a connection at all.
//
// Usage: pg-net-gate MODE   (missing|scoped|trusted)
// scoped expects SA_POLICY_JSON to allow connect:127.0.0.1:<port>;
// the port is ephemeral, so the shell wrapper cannot know it ahead:
// instead the probe re-execs itself per mode is overkill -- scoped
// uses a fixed loopback port chosen by the wrapper via PG_GATE_PORT.
#include <arpa/inet.h>
#include <netinet/in.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

extern int32_t sa_pg_connect(const char *, uint64_t, uint32_t, const char *,
                             uint64_t, const char *, uint64_t, const char *,
                             uint64_t, uint32_t, uint32_t, uint64_t *);
extern int32_t sa_pg_close(uint64_t);

static void put32(unsigned char *p, uint32_t v) {
    p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = v;
}
static int readn(int fd, unsigned char *buf, size_t n) {
    size_t got = 0;
    while (got < n) {
        ssize_t r = read(fd, buf + got, n - got);
        if (r <= 0) return -1;
        got += (size_t)r;
    }
    return 0;
}
// Fake server: startup -> cleartext request -> password -> ok tail.
static void serve(int listen_fd, int report_fd) {
    int c = accept(listen_fd, NULL, NULL);
    if (c < 0) { (void)!write(report_fd, "0", 1); _exit(0); }
    (void)!write(report_fd, "1", 1);
    unsigned char hdr[4];
    if (readn(c, hdr, 4) < 0) _exit(0);
    uint32_t len = (hdr[0] << 24) | (hdr[1] << 16) | (hdr[2] << 8) | hdr[3];
    unsigned char buf[512];
    if (len < 4 || len - 4 > sizeof buf || readn(c, buf, len - 4) < 0) _exit(0);
    unsigned char msg[64];
    msg[0] = 'R'; put32(msg + 1, 8); put32(msg + 5, 3); // cleartext
    (void)!write(c, msg, 9);
    unsigned char ph[5];
    if (readn(c, ph, 5) < 0) _exit(0);
    uint32_t plen = (ph[1] << 24) | (ph[2] << 16) | (ph[3] << 8) | ph[4];
    if (plen < 4 || plen - 4 > sizeof buf || readn(c, buf, plen - 4) < 0) _exit(0);
    size_t o = 0;
    msg[o++] = 'R'; put32(msg + o, 8); o += 4; put32(msg + o, 0); o += 4;
    const char *ps = "server_version\0" "16.0\0";
    msg[o++] = 'S'; put32(msg + o, 4 + 21); o += 4;
    memcpy(msg + o, ps, 21); o += 21;
    msg[o++] = 'K'; put32(msg + o, 12); o += 4;
    put32(msg + o, 4242); o += 4; put32(msg + o, 777); o += 4;
    msg[o++] = 'Z'; put32(msg + o, 5); o += 4; msg[o++] = 'I';
    (void)!write(c, msg, o);
    // Drain until client closes.
    while (read(c, buf, sizeof buf) > 0) {}
    _exit(0);
}

int main(int argc, char **argv) {
    if (argc != 2) return 64;
    const char *mode = argv[1];
    const char *port_env = getenv("PG_GATE_PORT");
    int port = port_env ? atoi(port_env) : 0;
    int listen_fd = socket(AF_INET, SOCK_STREAM, 0);
    int one = 1;
    setsockopt(listen_fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(0x7f000001);
    addr.sin_port = htons((uint16_t)port);
    if (bind(listen_fd, (struct sockaddr *)&addr, sizeof addr) < 0) return 70;
    if (listen(listen_fd, 1) < 0) return 70;
    socklen_t alen = sizeof addr;
    getsockname(listen_fd, (struct sockaddr *)&addr, &alen);
    port = ntohs(addr.sin_port);

    int pipefd[2];
    if (pipe(pipefd) < 0) return 70;
    pid_t pid = fork();
    if (pid == 0) {
        close(pipefd[0]);
        serve(listen_fd, pipefd[1]);
    }
    close(pipefd[1]);
    close(listen_fd);

    uint64_t handle = 0;
    int32_t rc = sa_pg_connect("127.0.0.1", 9, (uint32_t)port, "kit", 3,
                               "secret", 6, "db", 2, 3000, 0, &handle);
    if (rc == 0) sa_pg_close(handle);
    char seen = '?';
    // Server reports on accept; in deny mode it never accepts, so
    // poll briefly then kill it.
    struct timeval tv = {0, 300000};
    fd_set rf;
    FD_ZERO(&rf);
    FD_SET(pipefd[0], &rf);
    if (select(pipefd[0] + 1, &rf, NULL, NULL, &tv) > 0)
        (void)!read(pipefd[0], &seen, 1);
    else
        seen = '0';
    kill(pid, 9);
    waitpid(pid, NULL, 0);

    int expect_rc = strcmp(mode, "missing") == 0 ? 10 : 0;
    char expect_seen = strcmp(mode, "missing") == 0 ? '0' : '1';
    int pass = rc == expect_rc && seen == expect_seen;
    printf("%s pg-net-gate %s rc=%d server_saw=%c\n",
           pass ? "PASS" : "FAIL", mode, rc, seen);
    return pass ? 0 : 1;
}
