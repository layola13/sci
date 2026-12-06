#define _GNU_SOURCE
#if defined(__wasi__)
/* Baseline wasm32-wasi has neither a host pthread implementation nor the
 * atomics CPU feature: wasi-libc's <pthread.h> emits memory.atomic.wait32
 * inline asm that the baseline target rejects. Keep the three host-shim
 * symbols in the wasm archive with a no-threads stance instead of including
 * that header; callers see EINVAL (22) rather than a link error. */
int sa_host_pthread_create(void *thread, const void *attr, void *(*start_routine)(void *), void *arg) {
    (void)thread;
    (void)attr;
    (void)start_routine;
    (void)arg;
    return 22;
}

int sa_host_pthread_join(void *thread, void **retval) {
    (void)thread;
    (void)retval;
    return 22;
}

int sa_host_pthread_detach(void *thread) {
    (void)thread;
    return 22;
}
#else
#include <dlfcn.h>
#include <pthread.h>

typedef int (*pthread_create_fn)(pthread_t *, const pthread_attr_t *, void *(*)(void *), void *);
typedef int (*pthread_join_fn)(pthread_t, void **);
typedef int (*pthread_detach_fn)(pthread_t);

static void *lookup_pthread_symbol(const char *name) {
#if defined(__GLIBC__)
    void *symbol = dlvsym(RTLD_NEXT, name, "GLIBC_2.34");
    if (symbol != 0) return symbol;
    symbol = dlvsym(RTLD_NEXT, name, "GLIBC_2.2.5");
    if (symbol != 0) return symbol;
#else
    void *symbol = dlsym(RTLD_NEXT, name);
    return symbol;
#endif
    return dlsym(RTLD_NEXT, name);
}

int sa_host_pthread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*start_routine)(void *), void *arg) {
    pthread_create_fn fn = (pthread_create_fn)lookup_pthread_symbol("pthread_create");
    if (fn == 0) return 22;
    return fn(thread, attr, start_routine, arg);
}

int sa_host_pthread_join(pthread_t thread, void **retval) {
    pthread_join_fn fn = (pthread_join_fn)lookup_pthread_symbol("pthread_join");
    if (fn == 0) return 22;
    return fn(thread, retval);
}

int sa_host_pthread_detach(pthread_t thread) {
    pthread_detach_fn fn = (pthread_detach_fn)lookup_pthread_symbol("pthread_detach");
    if (fn == 0) return 22;
    return fn(thread);
}
#endif
