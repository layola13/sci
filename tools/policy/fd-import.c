/* Linux positive and negative authority invariants. The caller owns every
   descriptor; denied adoption never consumes one. Only loopback is used. */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include "sa_std.h"

#define CHECK(cond) do { if (!(cond)) { \
    fprintf(stderr, "failed: %s (line %d, errno=%d)\n", #cond, __LINE__, errno); return 1; \
} } while (0)
typedef int32_t (*adopt_fn)(int32_t, uint64_t *);

/* Some isolated builders do not expose AF_UNIX socket creation. Record each
   unsupported shape as a skip, never a pass. The default CI run is strict. */
static int unavailable(void) {
    return errno == EPERM || errno == EACCES || errno == EAFNOSUPPORT || errno == EPROTONOSUPPORT;
}

int main(int argc, char **argv) {
    CHECK(argc == 2);
    const int trusted = !strcmp(argv[1], "trusted");
    int inet_listener = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in local = {.sin_family = AF_INET, .sin_port = 0};
    local.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    CHECK(inet_listener >= 0);
    CHECK(bind(inet_listener, (struct sockaddr *)&local, sizeof local) == 0);
    CHECK(listen(inet_listener, 1) == 0);
    socklen_t addrlen = sizeof local;
    CHECK(getsockname(inet_listener, (struct sockaddr *)&local, &addrlen) == 0);
    int peer = socket(AF_INET, SOCK_STREAM, 0);
    CHECK(peer >= 0 && connect(peer, (struct sockaddr *)&local, addrlen) == 0);
    int inet_stream = accept(inet_listener, NULL, NULL);
    CHECK(inet_stream >= 0);

    int unix_listener = socket(AF_UNIX, SOCK_STREAM, 0);
    /* Linux autobind allocates a fresh local name without creating any
       filesystem socket. Nothing ever connects to this listener. */
    struct sockaddr_un un = {.sun_family = AF_UNIX};
    if (unix_listener >= 0) {
        CHECK(bind(unix_listener, (struct sockaddr *)&un, sizeof un.sun_family) == 0);
        CHECK(listen(unix_listener, 1) == 0);
    } else {
        CHECK(unavailable());
    }
    int stream[2] = {-1, -1}, dgram[2] = {-1, -1};
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, stream) != 0) CHECK(unavailable());
    if (socketpair(AF_UNIX, SOCK_DGRAM, 0, dgram) != 0) CHECK(unavailable());
    struct sample { const char *name; adopt_fn adopt; int fd; } samples[] = {
        {"file", sa_std_fs_file_from_raw_fd, open("owned.txt", O_RDONLY)},
        {"tcp-listener", sa_std_net_tcp_listener_from_raw_fd, inet_listener},
        {"tcp-stream", sa_std_net_tcp_stream_from_raw_fd, inet_stream},
        {"udp", sa_std_net_udp_from_raw_fd, socket(AF_INET, SOCK_DGRAM, 0)},
        {"unix-listener", sa_std_net_unix_listener_from_raw_fd, unix_listener},
        {"unix-stream", sa_std_net_unix_stream_from_raw_fd, stream[0]},
        {"unix-datagram", sa_std_net_unix_datagram_from_raw_fd, dgram[0]}
    };
    size_t skipped = 0;
    for (size_t i = 0; i < sizeof(samples) / sizeof(samples[0]); i++) {
        const struct sample s = samples[i];
        if (i >= 4 && s.fd < 0) {
            fprintf(stderr, "SKIP %s %s: address family unavailable in this host\n", argv[1], s.name);
            skipped++;
            continue;
        }
        CHECK(s.fd >= 0);
        uint64_t handle = 99;
        int rc = s.adopt(s.fd, &handle);
        if (trusted) {
            CHECK(rc == SA_STD_OK && handle != 0);
            CHECK(sa_std_close(handle) == SA_STD_OK);
            errno = 0;
            CHECK(fcntl(s.fd, F_GETFD) == -1 && errno == EBADF);
        } else {
            CHECK(rc == SA_STD_ERR_PERMISSION_DENIED && handle == 0);
            CHECK(fcntl(s.fd, F_GETFD) >= 0);
            CHECK(close(s.fd) == 0);
        }
        printf("PASS %s %s\n", argv[1], s.name);
    }
    if (stream[1] >= 0) CHECK(close(stream[1]) == 0);
    if (dgram[1] >= 0) CHECK(close(dgram[1]) == 0);
    CHECK(close(peer) == 0);
    const char *partial = getenv("FD_ALLOW_UNAVAILABLE");
    if (skipped && (!partial || strcmp(partial, "1"))) return 77;
    return 0;
}
