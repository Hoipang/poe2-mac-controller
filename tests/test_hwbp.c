// Tests for the hardware-breakpoint engine, run in a hardened-runtime process like the game.
// The engine lives in a separate dylib (as in the real library), so its __interpose entries apply to this executable.
#include <mach/mach.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#include "../src/hwbp.h"

static int failures;
#define CHECK(c, ...) do { if (c) printf("  ok   " __VA_ARGS__); else { printf("  FAIL " __VA_ARGS__); failures++; } printf("\n"); } while (0)

// Same shape as the game's Mac support check: accepts only modes 1 and 4.
__attribute__((noinline)) int supported(int m) { __asm__ volatile(""); return m == 1 || m == 4; }
static volatile int arg2 = 2;

static bool gate_support(arm_thread_state64_t *s) {  // the real library's handler logic: return (m in {1,2,4}) to lr
    uint32_t m = (uint32_t)s->__x[0];
    s->__x[0] = m == 1 || m == 2 || m == 4;
    arm_thread_state64_set_pc_fptr(*s, (void *)arm_thread_state64_get_lr(*s));
    return true;
}

static void say(const char *fmt, ...) { (void)fmt; }

// ---- a thread that exists before install ----
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cv = PTHREAD_COND_INITIALIZER;
static int go, early_result = -1;
static void *early(void *a) {
    (void)a;
    pthread_mutex_lock(&mu);
    while (!go) pthread_cond_wait(&cv, &mu);
    pthread_mutex_unlock(&mu);
    early_result = supported(arg2);
    return NULL;
}
static int late_result = -1;
static void *late(void *a) { (void)a; late_result = supported(arg2); return NULL; }

// ---- foreign breakpoint → SIGTRAP ----
static sigjmp_buf jb;
static void on_trap(int sig) { (void)sig; siglongjmp(jb, 1); }

// ---- a later EXC_BREAKPOINT registration (as a crash reporter might do) ----
#include "mach_exc.h"
extern boolean_t mach_exc_server(mach_msg_header_t *, mach_msg_header_t *);
static _Atomic int foreign_seen;
static mach_port_t other_port;
kern_return_t catch_mach_exception_raise(mach_port_t p, mach_port_t th, mach_port_t t, exception_type_t e,
                                         mach_exception_data_t c, mach_msg_type_number_t n) {
    (void)p; (void)e; (void)c; (void)n;
    atomic_fetch_add(&foreign_seen, 1);
    arm_thread_state64_t s;  // skip the brk
    mach_msg_type_number_t cnt = ARM_THREAD_STATE64_COUNT;
    thread_get_state(th, ARM_THREAD_STATE64, (thread_state_t)&s, &cnt);
    arm_thread_state64_set_pc_fptr(s, (void *)(arm_thread_state64_get_pc(s) + 4));
    thread_set_state(th, ARM_THREAD_STATE64, (thread_state_t)&s, cnt);
    mach_port_deallocate(mach_task_self(), th);
    mach_port_deallocate(mach_task_self(), t);
    return KERN_SUCCESS;
}
kern_return_t catch_mach_exception_raise_state(mach_port_t a, exception_type_t b, const mach_exception_data_t c, mach_msg_type_number_t d, int *e, const thread_state_t f, mach_msg_type_number_t g, thread_state_t h, mach_msg_type_number_t *i) { (void)a;(void)b;(void)c;(void)d;(void)e;(void)f;(void)g;(void)h;(void)i; return KERN_FAILURE; }
kern_return_t catch_mach_exception_raise_state_identity(mach_port_t a, mach_port_t b, mach_port_t c, exception_type_t d, mach_exception_data_t e, mach_msg_type_number_t f, int *g, thread_state_t h, mach_msg_type_number_t i, thread_state_t j, mach_msg_type_number_t *k) { (void)a;(void)b;(void)c;(void)d;(void)e;(void)f;(void)g;(void)h;(void)i;(void)j;(void)k; return KERN_FAILURE; }
static void *other_server(void *a) { (void)a; mach_msg_server(mach_exc_server, 4096, other_port, 0); return NULL; }

static mach_port_urefs_t task_refs(void) {
    mach_port_urefs_t r = 0;
    mach_port_get_refs(mach_task_self(), mach_task_self(), MACH_PORT_RIGHT_SEND, &r);
    return r;
}

int main(void) {
    printf("hardware breakpoint engine\n");
    CHECK(supported(arg2) == 0, "before install: supported(2) == 0");
    pthread_t e; pthread_create(&e, NULL, early, NULL);

    uint64_t addr[1] = {(uint64_t)supported};
    hwbp_handler fn[1] = {gate_support};
    CHECK(hwbp_install(addr, fn, 1, say), "install");

    CHECK(supported(arg2) == 1, "main thread: supported(2) == 1");
    CHECK(supported(1) == 1 && supported(4) == 1 && supported(3) == 0, "other modes unchanged (1, 4 yes; 3 no)");
    pthread_mutex_lock(&mu); go = 1; pthread_cond_signal(&cv); pthread_mutex_unlock(&mu); pthread_join(e, NULL);
    CHECK(early_result == 1, "thread created before install is redirected");
    pthread_t l; pthread_create(&l, NULL, late, NULL); pthread_join(l, NULL);
    CHECK(late_result == 1, "thread created after install is redirected");

    signal(SIGTRAP, on_trap);
    int trapped = 0;
    if (!sigsetjmp(jb, 1)) __builtin_debugtrap(); else trapped = 1;
    CHECK(trapped, "foreign brk still becomes SIGTRAP (game crash handling unchanged)");

    mach_port_urefs_t r0 = task_refs();
    struct timespec a, b;
    clock_gettime(CLOCK_MONOTONIC, &a);
    int n = 0;
    for (int i = 0; i < 20000; i++) n += supported(arg2);
    clock_gettime(CLOCK_MONOTONIC, &b);
    double us = ((b.tv_sec - a.tv_sec) * 1e9 + (b.tv_nsec - a.tv_nsec)) / 20000 / 1000;
    CHECK(n == 20000, "20000 redirected calls, %.1f us per hit", us);
    CHECK(hwbp_hits(0) >= 20000, "hit counter: %llu", (unsigned long long)hwbp_hits(0));
    mach_port_urefs_t r1 = task_refs();
    CHECK(r1 <= r0 + 2, "no port-right leak (task send refs %u -> %u)", r0, r1);

    hwbp_enable(0, false);
    uint64_t h0 = hwbp_hits(0);
    int off = supported(arg2);
    pthread_t l2; pthread_create(&l2, NULL, late, NULL); pthread_join(l2, NULL);
    CHECK(off == 0 && late_result == 0 && hwbp_hits(0) == h0, "disabled: the function runs untouched on every thread");
    hwbp_enable(0, true);
    pthread_t l3; pthread_create(&l3, NULL, late, NULL); pthread_join(l3, NULL);
    CHECK(supported(arg2) == 1 && late_result == 1, "enabled again: redirected on every thread");

    // Another component registers for EXC_BREAKPOINT afterwards (through the interposed call).
    mach_port_allocate(mach_task_self(), MACH_PORT_RIGHT_RECEIVE, &other_port);
    mach_port_insert_right(mach_task_self(), other_port, other_port, MACH_MSG_TYPE_MAKE_SEND);
    pthread_t os; pthread_create(&os, NULL, other_server, NULL);
    kern_return_t kr = task_set_exception_ports(mach_task_self(), EXC_MASK_BREAKPOINT, other_port,
                                                EXCEPTION_DEFAULT | MACH_EXCEPTION_CODES, THREAD_STATE_NONE);
    CHECK(kr == KERN_SUCCESS, "later registration accepted");
    CHECK(supported(arg2) == 1, "our breakpoint still works after it");
    __builtin_debugtrap();  // forwarded to the later handler, which skips it
    CHECK(atomic_load(&foreign_seen) == 1, "foreign brk forwarded to the later handler");

    printf(failures ? "%d FAILED\n" : "all passed\n", failures);
    return failures != 0;
}
