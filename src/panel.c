// area panel fix: see panel.h.
#include "panel.h"

#include <stdatomic.h>
#include <string.h>

enum { SEL_POINTER = 0x628, SEL_NUMBER = 0x630, SEL_NONE = 125 };  // checked against the game's reset (resolver.h)

static _Atomic uint64_t made, cleared;
uint64_t panel_made(void) { return atomic_load(&made); }
uint64_t panel_cleared(void) { return atomic_load(&cleared); }

// At: str w9, [x19, #0x630] in the constructor (x19 = the new panel, w9 = 125).
bool gate_panel(arm_thread_state64_t *s) {
    uint8_t *p = (uint8_t *)s->__x[19];
    uint32_t number = (uint32_t)s->__x[9];
    memcpy(p + SEL_NUMBER, &number, 4);  // the instruction itself
    if (number == SEL_NONE) {
        _Atomic uint64_t *sel = (_Atomic uint64_t *)(p + SEL_POINTER);
        if (atomic_exchange(sel, 0)) atomic_fetch_add(&cleared, 1);
    }
    atomic_fetch_add(&made, 1);
    arm_thread_state64_set_pc_fptr(*s, (void *)(arm_thread_state64_get_pc(*s) + 4));
    return true;
}
