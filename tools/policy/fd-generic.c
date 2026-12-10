/* Transfer invariants on our own regular file only. stdin is explicitly
   redirected to that same private fixture by the test driver. */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "sa_std.h"
#define CHECK(cond) do { if (!(cond)) { \
    fprintf(stderr, "failed %s:%d: %s (errno=%d)\n", __FILE__, __LINE__, #cond, errno); return 1; \
} } while (0)
int main(int argc, char **argv) {
    CHECK(argc == 2);
    const int trusted = !strcmp(argv[1], "trusted");
    const int want = trusted ? SA_STD_OK : SA_STD_ERR_PERMISSION_DENIED;
    uint64_t h = 99;
    int raw = open("owned.txt", O_RDONLY);
    CHECK(raw >= 0 && sa_std_fd_from_raw(raw, &h) == want);
    if (trusted) {
        CHECK(h && sa_std_close(h) == SA_STD_OK);
        errno = 0;
        CHECK(fcntl(raw, F_GETFD) == -1 && errno == EBADF);
    } else {
        CHECK(h == 0 && fcntl(raw, F_GETFD) >= 0 && close(raw) == 0);
    }
    printf("PASS generic %s from-raw\n", argv[1]);

    raw = open("owned.txt", O_RDONLY);
    h = 99;
    CHECK(raw >= 0 && sa_std_fd_dup_raw(raw, &h) == want);
    if (trusted) CHECK(h && sa_std_close(h) == SA_STD_OK);
    else CHECK(h == 0);
    CHECK(fcntl(raw, F_GETFD) >= 0 && close(raw) == 0);
    printf("PASS generic %s dup-raw\n", argv[1]);

    raw = open("owned.txt", O_RDONLY);
    CHECK(raw >= 0 && sa_std_fd_close_raw(raw) == want);
    if (trusted) {
        errno = 0;
        CHECK(fcntl(raw, F_GETFD) == -1 && errno == EBADF);
    } else {
        CHECK(fcntl(raw, F_GETFD) >= 0 && close(raw) == 0);
    }
    printf("PASS generic %s close-raw\n", argv[1]);

    CHECK(sa_std_fd_dup(sa_std_stdin(), &h) == SA_STD_OK && h);
    int32_t borrowed = 99, moved = 99;
    CHECK(sa_std_fd_as_raw(h, &borrowed) == want);
    if (trusted) CHECK(borrowed >= 0 && fcntl(borrowed, F_GETFD) >= 0);
    else CHECK(borrowed == -1);
    printf("PASS generic %s as-raw\n", argv[1]);
    CHECK(sa_std_fd_into_raw(h, &moved) == want);
    uint8_t bytes[8];
    if (trusted) {
        CHECK(moved == borrowed && read(moved, bytes, sizeof bytes) == sizeof bytes);
        CHECK(sa_std_close(h) == SA_STD_ERR_INVALID_HANDLE && close(moved) == 0);
    } else {
        uint64_t n = 0;
        CHECK(moved == -1 && sa_std_read(h, bytes, sizeof bytes, &n) == SA_STD_OK);
        CHECK(n == sizeof bytes && sa_std_close(h) == SA_STD_OK);
    }
    CHECK(!memcmp(bytes, "fixture\n", sizeof bytes));
    printf("PASS generic %s into-raw\n", argv[1]);
    return 0;
}
