// muse 55142 POSIX reference probe: denial caliber for process run gate.
// Policy from env: legacy (no SA_POLICY_*) must deny with 10 and spawn
// nothing; SA_POLICY_ALLOW_ALL=1 must run /bin/true successfully (0).
// This is the caliber the Windows gate mirrors; Windows runtime itself
// is not exercised (no wine/Windows host).
#include <stdio.h>
#include <stdint.h>
#include <string.h>
typedef struct { const uint8_t* data; uint64_t len; } SaProcessArgv;
int32_t sa_std_process_run(const SaProcessArgv*, uint64_t, uint64_t*);
int32_t sa_std_process_spawn(const SaProcessArgv*, uint64_t, uint64_t*);
int32_t sa_std_process_exec_capture(const SaProcessArgv*, uint64_t, uint32_t*, uint64_t*, uint64_t*);
int32_t sa_std_process_wait(uint64_t, uint32_t*);
int32_t sa_std_close(uint64_t);
int main(void) {
    const char* prog = "/bin/true";
    SaProcessArgv argv[1] = {{ (const uint8_t*)prog, strlen(prog) }};
    uint64_t h = 999;
    int32_t run = sa_std_process_run(argv, 1, &h);
    printf("run status=%d handle=%llu\n", run, (unsigned long long)h);
    if (run == 0 && h) { uint32_t code = 999; int32_t w = sa_std_process_wait(h, &code);
        printf("run wait=%d code=%u\n", w, code); sa_std_close(h); }
    h = 999;
    int32_t spawn = sa_std_process_spawn(argv, 1, &h);
    printf("spawn status=%d handle=%llu\n", spawn, (unsigned long long)h);
    if (spawn == 0 && h) { uint32_t code = 999; int32_t w = sa_std_process_wait(h, &code);
        printf("spawn wait=%d code=%u\n", w, code); sa_std_close(h); }
    uint32_t code = 999; uint64_t out = 999, err = 999;
    int32_t cap = sa_std_process_exec_capture(argv, 1, &code, &out, &err);
    printf("exec_capture status=%d code=%u stdout=%llu stderr=%llu\n", cap, code,
           (unsigned long long)out, (unsigned long long)err);
    if (cap == 0) { if (out) sa_std_close(out); if (err) sa_std_close(err); }
    return 0;
}
