#include <stddef.h>
#include <stdlib.h>
#include <string.h>

// SEG-101: the slim driver links this stub in place of the real LLVM-C
// shim, so `sa-slim` has no DT_NEEDED on libLLVM. Every entry point that
// genuinely needs LLVM returns a non-zero status with a message that
// names the missing capability. No route may silently fall back to a
// different backend: callers surface this text through
// `printLlvmcEmitError` as `error[LLVMBackend]: ...` and exit non-zero.
static char *sa_llvmc_stub_error(void) {
    const char *message =
        "LLVM backend unavailable: this driver is built without libLLVM. "
        "The route requires LLVM; use the stock 'sa' binary (built with "
        "-Dllvm=true) or the LLVM-free asm route 'sa build-asm'.";
    size_t len = strlen(message) + 1;
    char *out = (char *)malloc(len);
    if (out == 0) return 0;
    memcpy(out, message, len);
    return out;
}

void sa_llvmc_free(void *ptr) { free(ptr); }

int sa_llvmc_init_native_target(char **out_error) {
    if (out_error != 0) *out_error = sa_llvmc_stub_error();
    return 1;
}

int sa_llvmc_make_minimal_module_bitcode(unsigned char **out_bytes, size_t *out_len, char **out_error) {
    if (out_bytes != 0) *out_bytes = 0;
    if (out_len != 0) *out_len = 0;
    if (out_error != 0) *out_error = sa_llvmc_stub_error();
    return 1;
}

int sa_llvmc_emit_module_bitcode(const void *module, int opt_level, unsigned char **out_bytes, size_t *out_len, char **out_error) {
    (void)module;
    (void)opt_level;
    if (out_bytes != 0) *out_bytes = 0;
    if (out_len != 0) *out_len = 0;
    if (out_error != 0) *out_error = sa_llvmc_stub_error();
    return 1;
}

int sa_llvmc_emit_module_object(const void *module, const char *out_path, int opt_level, char **out_error) {
    (void)module;
    (void)out_path;
    (void)opt_level;
    if (out_error != 0) *out_error = sa_llvmc_stub_error();
    return 1;
}

int sa_llvmc_emit_module_artifacts(const void *module, const char *out_bitcode_path, const char *out_object_path, int opt_level, char **out_error) {
    (void)module;
    (void)out_bitcode_path;
    (void)out_object_path;
    (void)opt_level;
    if (out_error != 0) *out_error = sa_llvmc_stub_error();
    return 1;
}
