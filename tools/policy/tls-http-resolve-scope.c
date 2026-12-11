/* Acceptance probe: the TLS/http/resolve host-authority gates must honour
 * the existing central policy gate (policyAllows, the same gate the fs
 * segment and tcp_connect/tcp_listen already use).
 *
 * Covered (11 gate points, 10 public entrypoints):
 *   sa_std_tls_client_connect, sa_std_tls_client_connect_config,
 *   sa_std_tls_shaped_connect, sa_std_tls_server_ctx_create,
 *   sa_http_client_req_send, sa_http_client_req_send_async,
 *   sa_http_fetch_bytes (all via httpRequestExecOnce),
 *   sa_http_client_req_send_v2 (via executeRequestV2),
 *   sa_http_server_start, sa_http_server_start_v2,
 *   sa_std_net_to_socket_addr_list, sa_std_net_to_socket_addr_first,
 *   sa_std_net_addr_reverse_lookup.
 *
 * Each process runs in a fresh, test-owned directory; no operator files.
 * Deny arms require rc == SA_STD_ERR_PERMISSION_DENIED (10) (or the
 * per-surface denial mapping: http v1 AbiStatus.failed (2), fetch_bytes 6,
 * v2 NetworkStatus io_error (6), http server start failed (2) /
 * start_v2 io_error (6)), out handles cleared to 0, and no side effect
 * (no TCP dial, no bind, no file read observable via the call outcome).
 * Allow arms require rc == SA_STD_OK / ok and the effect to happen
 * (TLS handshake reached, HTTP 200, bind listening, name resolved).
 *
 * Modes (one process each; policy via SA_POLICY_JSON / SA_POLICY_ALLOW_ALL,
 * set by tls-http-resolve-scope.sh):
 *   missing (no policy), denied (net deny + fs deny),
 *   connect-only (net allow-list connect:127.0.0.1:*),
 *   listen-only (net allow-list listen:127.0.0.1:*),
 *   fs-read-approved (fs allow-list read ["approved"]),
 *   resolve-asym (net allow-list connect:localhost:*),
 *   managed-all (net allow + fs allow), trusted (SA_POLICY_ALLOW_ALL=1).
 *
 * Live servers are started by the .sh and their ports passed on argv:
 *   check <mode> <http_port> <tls_port> <srv_port1> <srv_port2>
 * The TLS server presents a cert signed by the fixture CA (ca.crt); the
 * plain/shaped connect allow arm expects SA_STD_ERR_TLS_VERIFY (-100)
 * (gate passed, dial+handshake ran, system bundle does not trust the
 * fixture CA); the config connect allow arm adds the fixture CA via
 * sa_std_tls_client_config_add_ca_file and expects SA_STD_OK.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>
#include "sa_std.h"

#define U(S) (const uint8_t *)(S), strlen(S)

/* AbiStatus: ok=0, failed=2. NetworkStatus: ok=0, io_error=6.
 * SA_STD_ERR_TLS_VERIFY (-100) is a Zig-side const, not in sa_std.h. */
#define ABI_OK 0u
#define ABI_FAILED 2u
#define NET_IO_ERROR 6u
#define SA_STD_ERR_TLS_VERIFY (-100)

static int failures = 0;
static const char *mode;
static int http_port, tls_port, srv_port1, srv_port2;

static void expect(const char *api, int ok, const char *detail) {
    if (ok) {
        printf("PASS %s %s\n", mode, api);
    } else {
        fprintf(stderr, "FAIL %s %s: %s\n", mode, api, detail);
        failures++;
    }
}

/* Raw TCP connect to 127.0.0.1:port: 1 if the connect succeeds. */
static int tcp_probe(int port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return 0;
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof addr);
    addr.sin_family = AF_INET;
    addr.sin_port = htons((uint16_t)port);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int rc = connect(fd, (struct sockaddr *)&addr, sizeof addr);
    close(fd);
    return rc == 0;
}

/* ---------- TLS client ---------- */
static void check_tls_connect(int allowed) {
    uint64_t handle = 999;
    int rc = sa_std_tls_client_connect(U("127.0.0.1"), (uint32_t)tls_port, &handle);
    char detail[160];
    snprintf(detail, sizeof detail, "rc %d handle %llu (tls_port %d)", rc,
             (unsigned long long)handle, tls_port);
    if (allowed) {
        /* Gate passed: dial+handshake ran, verification fails on the
         * fixture self-signed chain (system bundle does not trust it). */
        expect("tls_client_connect", rc == SA_STD_ERR_TLS_VERIFY && handle == 0, detail);
    } else {
        expect("tls_client_connect", rc == SA_STD_ERR_PERMISSION_DENIED && handle == 0, detail);
    }
}

/* config add_ca_file requires an absolute path (sa_tls_client_config.zig);
 * the probe runs with cwd == the mode dir, where ca.crt was copied. */
static void abs_path(const char *name, char *out, size_t out_len) {
    char cwd[1024];
    if (getcwd(cwd, sizeof cwd) == NULL) {
        snprintf(out, out_len, "%s", name);
        return;
    }
    snprintf(out, out_len, "%s/%s", cwd, name);
}

static void check_tls_connect_config(int allowed) {
    uint64_t cfg = 0;
    int rc = sa_std_tls_client_config_new(&cfg);
    if (rc != SA_STD_OK || cfg == 0) {
        expect("tls_client_config_new", 0, "config_new failed");
        return;
    }
    expect("tls_client_config_new", 1, "");
    char ca_abs[1200];
    abs_path("ca.crt", ca_abs, sizeof ca_abs);
    rc = sa_std_tls_client_config_add_ca_file(cfg, (const uint8_t *)ca_abs, strlen(ca_abs));
    if (rc != SA_STD_OK) {
        expect("tls_client_config_add_ca", 0, "add_ca_file failed");
        sa_std_tls_client_config_free(cfg);
        return;
    }
    expect("tls_client_config_add_ca", 1, "");
    uint64_t handle = 999;
    rc = sa_std_tls_client_connect_config(U("127.0.0.1"), (uint32_t)tls_port, cfg, &handle);
    char detail[160];
    snprintf(detail, sizeof detail, "rc %d handle %llu (tls_port %d)", rc,
             (unsigned long long)handle, tls_port);
    if (allowed) {
        expect("tls_client_connect_config", rc == SA_STD_OK && handle != 0, detail);
    } else {
        expect("tls_client_connect_config", rc == SA_STD_ERR_PERMISSION_DENIED && handle == 0, detail);
    }
    sa_std_tls_client_config_free(cfg);
}

static void check_tls_shaped_connect(int allowed) {
    uint64_t handle = 999;
    int rc = sa_std_tls_shaped_connect(U("127.0.0.1"), (uint32_t)tls_port, NULL, 0, &handle);
    char detail[160];
    snprintf(detail, sizeof detail, "rc %d handle %llu (tls_port %d)", rc,
             (unsigned long long)handle, tls_port);
    if (allowed) {
        expect("tls_shaped_connect", rc == SA_STD_ERR_TLS_VERIFY && handle == 0, detail);
    } else {
        expect("tls_shaped_connect", rc == SA_STD_ERR_PERMISSION_DENIED && handle == 0, detail);
    }
}

/* ---------- TLS server ctx ---------- */
static void check_tls_server_ctx(const char *api, const char *cert, const char *key, int allowed) {
    uint64_t ctx = 999;
    int rc = sa_std_tls_server_ctx_create(U(cert), U(key), &ctx);
    char detail[192];
    snprintf(detail, sizeof detail, "rc %d ctx %llu (%s,%s)", rc,
             (unsigned long long)ctx, cert, key);
    if (allowed) {
        expect(api, rc == SA_STD_OK && ctx != 0, detail);
    } else {
        expect(api, rc == SA_STD_ERR_PERMISSION_DENIED && ctx == 0, detail);
    }
}

/* ---------- HTTP client ---------- */
static void *make_client(int v2) {
    void *client = NULL;
    uint32_t rc;
    if (v2) {
        rc = sa_http_client_new_v2(0, NULL, 0, &client);
    } else {
        rc = sa_http_client_new(0, &client);
    }
    if (rc != ABI_OK || client == NULL) return NULL;
    return client;
}

static void check_http_send(int allowed) {
    void *client = make_client(0);
    if (!client) { expect("http_client_new", 0, "client_new failed"); return; }
    expect("http_client_new", 1, "");
    char url[128];
    snprintf(url, sizeof url, "http://127.0.0.1:%d/", http_port);
    void *req = NULL;
    if (sa_http_client_req_new(client, 1, U(url), &req) != ABI_OK || req == NULL) {
        expect("http_req_new", 0, "req_new failed");
        sa_http_client_free(client);
        return;
    }
    expect("http_req_new", 1, "");
    void *resp = NULL;
    uint32_t rc = sa_http_client_req_send(req, &resp);
    char detail[160];
    snprintf(detail, sizeof detail, "rc %u resp %p (http_port %d)", rc, resp, http_port);
    if (allowed) {
        int ok = rc == ABI_OK && resp != NULL && sa_http_client_resp_status(resp) == 200;
        expect("http_req_send", ok, detail);
        if (resp) sa_http_client_resp_free(resp);
    } else {
        expect("http_req_send", rc == ABI_FAILED && resp == NULL, detail);
    }
    sa_http_client_req_free(req);
    sa_http_client_free(client);
}

static void check_http_send_async(int allowed) {
    void *client = make_client(0);
    if (!client) { expect("http_async_client_new", 0, "client_new failed"); return; }
    char url[128];
    snprintf(url, sizeof url, "http://127.0.0.1:%d/", http_port);
    void *req = NULL;
    if (sa_http_client_req_new(client, 1, U(url), &req) != ABI_OK || req == NULL) {
        expect("http_async_req_new", 0, "req_new failed");
        sa_http_client_free(client);
        return;
    }
    void *op = NULL;
    if (sa_http_client_req_send_async(req, &op) != ABI_OK || op == NULL) {
        expect("http_req_send_async", 0, "send_async failed");
        sa_http_client_req_free(req);
        sa_http_client_free(client);
        return;
    }
    uint8_t ready = 0;
    for (int i = 0; i < 200 && !ready; i++) {
        if (sa_http_client_async_poll(op, &ready) != ABI_OK) break;
        if (!ready) usleep(10000);
    }
    void *resp = NULL;
    uint32_t trc = sa_http_client_async_take_response(op, &resp);
    char detail[160];
    snprintf(detail, sizeof detail, "take rc %u resp %p ready %d", trc, resp, ready);
    if (allowed) {
        int ok = trc == ABI_OK && resp != NULL && sa_http_client_resp_status(resp) == 200;
        expect("http_req_send_async", ok, detail);
        if (resp) sa_http_client_resp_free(resp);
    } else {
        expect("http_req_send_async", trc == ABI_FAILED && resp == NULL, detail);
    }
    sa_http_client_async_free(op);
    sa_http_client_req_free(req);
    sa_http_client_free(client);
}

static void check_http_fetch_bytes(int allowed) {
    char url[128];
    snprintf(url, sizeof url, "http://127.0.0.1:%d/", http_port);
    uint8_t buf[8192];
    uint64_t out_len = 999;
    int rc = sa_http_fetch_bytes(U(url), buf, sizeof buf, &out_len);
    char detail[160];
    snprintf(detail, sizeof detail, "rc %d out_len %llu", rc, (unsigned long long)out_len);
    if (allowed) {
        expect("http_fetch_bytes", rc == 0 && out_len > 0, detail);
    } else {
        expect("http_fetch_bytes", rc == 6 && out_len == 0, detail);
    }
}

static void check_http_send_v2(int allowed) {
    void *client = make_client(1);
    if (!client) { expect("http_v2_client_new", 0, "client_new_v2 failed"); return; }
    char url[128];
    snprintf(url, sizeof url, "http://127.0.0.1:%d/", http_port);
    void *req = NULL;
    if (sa_http_client_req_new_v2(client, 1, U(url), &req) != ABI_OK || req == NULL) {
        expect("http_v2_req_new", 0, "req_new_v2 failed");
        sa_http_client_free(client);
        return;
    }
    void *resp = (void *)0x1;
    uint32_t rc = sa_http_client_req_send_v2(req, &resp);
    char detail[160];
    snprintf(detail, sizeof detail, "rc %u resp %p (http_port %d)", rc, resp, http_port);
    if (allowed) {
        expect("http_req_send_v2", rc == ABI_OK && resp != NULL, detail);
        /* NOTE: no v2 client resp free exists in the ABI (resp_free casts
         * to v1 HttpResponse); the response is intentionally leaked here —
         * the probe process exits immediately. */
    } else {
        expect("http_req_send_v2", rc == NET_IO_ERROR && resp == NULL, detail);
    }
    sa_http_client_req_free(req);
    sa_http_client_free(client);
}

/* ---------- HTTP server ---------- */
static void check_http_server_start(int allowed) {
    void *server = NULL;
    if (sa_http_server_new(&server) != ABI_OK || server == NULL) {
        expect("http_server_new", 0, "server_new failed");
        return;
    }
    expect("http_server_new", 1, "");
    uint32_t rc = sa_http_server_start(server, U("127.0.0.1"), (uint16_t)srv_port1);
    char detail[160];
    snprintf(detail, sizeof detail, "rc %u (srv_port %d)", rc, srv_port1);
    if (allowed) {
        int ok = rc == ABI_OK && tcp_probe(srv_port1);
        expect("http_server_start", ok, detail);
    } else {
        int ok = rc == ABI_FAILED && !tcp_probe(srv_port1);
        expect("http_server_start", ok, detail);
    }
    sa_http_server_free(server);
}

static void check_http_server_start_v2(int allowed) {
    void *server = NULL;
    if (sa_http_server_new_v2(&server) != ABI_OK || server == NULL) {
        expect("http_server_new_v2", 0, "server_new_v2 failed");
        return;
    }
    expect("http_server_new_v2", 1, "");
    uint32_t rc = sa_http_server_start_v2(server, U("127.0.0.1"), (uint16_t)srv_port2);
    char detail[160];
    snprintf(detail, sizeof detail, "rc %u (srv_port %d)", rc, srv_port2);
    if (allowed) {
        int ok = rc == ABI_OK && tcp_probe(srv_port2);
        expect("http_server_start_v2", ok, detail);
    } else {
        int ok = rc == NET_IO_ERROR && !tcp_probe(srv_port2);
        expect("http_server_start_v2", ok, detail);
    }
    sa_http_server_free_v2(server);
}

/* ---------- resolve ---------- */
static void check_resolve_list(int allowed, const char *host) {
    uint64_t list = 999;
    int rc = sa_std_net_to_socket_addr_list(U(host), 80, &list);
    char detail[160];
    snprintf(detail, sizeof detail, "rc %d list %llu (%s)", rc,
             (unsigned long long)list, host);
    if (allowed) {
        expect("net_to_socket_addr_list", rc == SA_STD_OK && list != 0, detail);
        if (rc == SA_STD_OK && list != 0) sa_std_net_addr_list_free(list);
    } else {
        expect("net_to_socket_addr_list", rc == SA_STD_ERR_PERMISSION_DENIED && list == 0, detail);
    }
}

static void check_resolve_first(int allowed, const char *host, uint64_t *out_handle) {
    uint64_t h = 999;
    int rc = sa_std_net_to_socket_addr_first(U(host), 80, &h);
    char detail[160];
    snprintf(detail, sizeof detail, "rc %d handle %llu (%s)", rc,
             (unsigned long long)h, host);
    if (allowed) {
        expect("net_to_socket_addr_first", rc == SA_STD_OK && h != 0, detail);
        if (out_handle) *out_handle = (rc == SA_STD_OK) ? h : 0;
    } else {
        expect("net_to_socket_addr_first", rc == SA_STD_ERR_PERMISSION_DENIED && h == 0, detail);
        if (out_handle) *out_handle = 0;
    }
}

static void check_reverse_lookup(int allowed, uint64_t addr) {
    uint8_t out[256];
    uint64_t out_len = 999;
    int rc = sa_std_net_addr_reverse_lookup(addr, out, sizeof out, &out_len);
    char detail[192];
    if (rc == SA_STD_OK && out_len < sizeof out) {
        out[out_len] = '\0';
        snprintf(detail, sizeof detail, "rc %d out_len %llu name '%.60s'", rc,
                 (unsigned long long)out_len, out);
    } else {
        snprintf(detail, sizeof detail, "rc %d out_len %llu", rc,
                 (unsigned long long)out_len);
    }
    if (allowed) {
        int ok = rc == SA_STD_OK && out_len > 0;
        expect("net_addr_reverse_lookup", ok, detail);
    } else {
        expect("net_addr_reverse_lookup", rc == SA_STD_ERR_PERMISSION_DENIED && out_len == 0, detail);
    }
}

/* Resolve a "localhost" list and return the first 127.0.0.1 addr handle (0 on failure). */
static uint64_t first_localhost_addr(void) {
    uint64_t list = 0;
    if (sa_std_net_to_socket_addr_list(U("localhost"), 80, &list) != SA_STD_OK || list == 0)
        return 0;
    uint64_t addr = 0;
    for (;;) {
        int32_t ok = 0;
        uint64_t a = 0;
        if (sa_std_net_addr_list_next(list, &ok, &a) != SA_STD_OK || !ok) break;
        char *h = (char *)sa_net_addr_host(a);
        uint64_t hl = sa_net_addr_host_len(a);
        if (hl == (uint64_t)9 && memcmp(h, "127.0.0.1", 9) == 0) { addr = a; break; }
    }
    sa_std_net_addr_list_free(list);
    return addr;
}

int main(int argc, char **argv) {
    if (argc != 6) {
        fprintf(stderr, "usage: check <mode> <http_port> <tls_port> <srv_port1> <srv_port2>\n");
        return 2;
    }
    mode = argv[1];
    http_port = atoi(argv[2]);
    tls_port = atoi(argv[3]);
    srv_port1 = atoi(argv[4]);
    srv_port2 = atoi(argv[5]);

    /* Policy matrix per mode. */
    int net_connect = 0, net_listen = 0, fs_read = 0, fs_all = 0;
    int resolve_localhost = 0; /* to_socket_addr_list("localhost") allowed? */
    int reverse_allowed = 0;   /* reverse_lookup on a 127.0.0.1 handle allowed? */
    if (!strcmp(mode, "missing") || !strcmp(mode, "denied")) {
        /* nothing allowed */
    } else if (!strcmp(mode, "connect-only")) {
        net_connect = 1; resolve_localhost = 0; reverse_allowed = 1;
    } else if (!strcmp(mode, "listen-only")) {
        net_listen = 1;
    } else if (!strcmp(mode, "fs-read-approved")) {
        fs_read = 1;
    } else if (!strcmp(mode, "resolve-asym")) {
        resolve_localhost = 1; reverse_allowed = 0;
    } else if (!strcmp(mode, "managed-all") || !strcmp(mode, "trusted")) {
        net_connect = 1; net_listen = 1; fs_read = 1; fs_all = 1;
        resolve_localhost = 1; reverse_allowed = 1;
    } else {
        fprintf(stderr, "unknown mode %s\n", mode);
        return 2;
    }

    /* TLS client (needs net connect). */
    check_tls_connect(net_connect);
    check_tls_connect_config(net_connect);
    check_tls_shaped_connect(net_connect);

    /* TLS server ctx (needs fs read on both paths). */
    check_tls_server_ctx("tls_server_ctx_create", "approved/cert.pem", "approved/key.pem", fs_read);
    check_tls_server_ctx("tls_server_ctx_create_cert_other", "other/cert.pem", "approved/key.pem", fs_all);
    check_tls_server_ctx("tls_server_ctx_create_key_other", "approved/cert.pem", "other/key.pem", fs_all);

    /* HTTP client (needs net connect). */
    check_http_send(net_connect);
    check_http_send_async(net_connect);
    check_http_fetch_bytes(net_connect);
    check_http_send_v2(net_connect);

    /* HTTP server (needs net listen). */
    check_http_server_start(net_listen);
    check_http_server_start_v2(net_listen);

    /* Resolve. */
    check_resolve_list(resolve_localhost, "localhost");
    uint64_t h127 = 0;
    check_resolve_first(net_connect, "127.0.0.1", &h127);
    if (h127) {
        check_reverse_lookup(reverse_allowed, h127);
    } else if (resolve_localhost) {
        /* resolve-asym mode: obtain the 127.0.0.1 handle via the
         * localhost list (allowed there), then reverse_lookup must deny. */
        uint64_t a = first_localhost_addr();
        if (a) {
            check_reverse_lookup(reverse_allowed, a);
        } else {
            expect("net_addr_reverse_lookup", 0, "no 127.0.0.1 addr from localhost list");
        }
    }
    /* In modes where neither resolve path yields a handle, the
     * reverse_lookup deny arm is covered by resolve-asym; note it. */
    if (!h127 && !resolve_localhost)
        printf("NOTE %s net_addr_reverse_lookup deny covered by resolve-asym mode\n", mode);

    if (failures) {
        fprintf(stderr, "FAIL %s: %d check(s) failed\n", mode, failures);
        return 1;
    }
    printf("PASS %s all\n", mode);
    return 0;
}
