// Adaptive-trigger probe: see triggers.h.
#include "triggers.h"

#include <mach/mach_vm.h>
#include <stdatomic.h>
#include <string.h>

enum { RING = 64 };
static trigger_req_t ring[RING];
static _Atomic uint64_t written, taken;
static uint64_t site;

void triggers_init(uint64_t call_site) { site = call_site; }

static bool read_mem(uint64_t addr, void *dst, size_t n) {
    mach_vm_size_t got = 0;
    return addr >= 0x100000000ULL && !(addr & 3) &&
           mach_vm_read_overwrite(mach_task_self(), addr, n, (mach_vm_address_t)dst, &got) == KERN_SUCCESS && got == n;
}

bool gate_trigger(arm_thread_state64_t *s) {
    if ((uint64_t)arm_thread_state64_get_pc(*s) != site) return false;
    uint64_t w = atomic_load_explicit(&written, memory_order_relaxed);
    if (w - atomic_load_explicit(&taken, memory_order_acquire) < RING) {  // full: drop (the probe only samples)
        trigger_req_t *r = &ring[w % RING];
        memset(r, 0, sizeof *r);
        uint32_t id = 0;
        if (read_mem(s->__x[1], &id, 4)) r->pad = id;
        r->arg = s->__x[2];
        r->mode = (uint32_t)s->__x[3];
        r->intensity = (uint8_t)s->__x[4];
        r->readable = read_mem(s->__x[2], r->bytes, sizeof r->bytes);
        atomic_store_explicit(&written, w + 1, memory_order_release);
    }
    // The call goes to `ret`: skipping it is the same as making it (x30 is restored by the caller's epilogue).
    arm_thread_state64_set_pc_fptr(*s, (void *)(site + 4));
    return true;
}

int triggers_take(trigger_req_t *out, int max) {
    uint64_t t = atomic_load_explicit(&taken, memory_order_relaxed), w = atomic_load_explicit(&written, memory_order_acquire);
    int n = 0;
    while (t < w && n < max) out[n++] = ring[t++ % RING];
    atomic_store_explicit(&taken, t, memory_order_release);
    return n;
}
