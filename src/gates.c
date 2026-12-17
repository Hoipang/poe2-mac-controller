// Breakpoint handlers for the input-mode gates: see gates.h. They run on the exception server thread while the game
// thread is stopped, so they only read memory and edit registers: no locks, no allocation, no logging.
#include "gates.h"

#include <string.h>
#include <wchar.h>

static uint64_t parser_ret;

void gates_init(uint64_t ret) { parser_ret = ret; }

static void jump(arm_thread_state64_t *s, uint64_t pc) { arm_thread_state64_set_pc_fptr(*s, (void *)pc); }

bool gate_support(arm_thread_state64_t *s) {
    uint32_t mode = (uint32_t)s->__x[0];  // the original compares w0 (cmp w19, #1 / #4)
    s->__x[0] = mode == 1 || mode == 2 || mode == 4;
    jump(s, arm_thread_state64_get_lr(*s));
    return true;
}

// libc++ std::wstring (standard layout, 24 bytes): long form {wchar_t *p; size_t size; size_t cap | 1 << 63},
// short form {wchar_t data[5]; ...; uint8 size} — the long flag is the top bit of the last byte.
bool gate_parser(arm_thread_state64_t *s) {
    const uint8_t *str = (const uint8_t *)(arm_thread_state64_get_sp(*s) + 8);
    const uint8_t last = str[23];
    const bool lng = last & 0x80;
    uint64_t len;
    const wchar_t *p;
    if (lng) { memcpy(&len, str + 8, 8); memcpy(&p, str, 8); }
    else { len = last; p = (const wchar_t *)str; }
    if (len == 7 && p && !wmemcmp(p, L"gamepad", 7)) {
        s->__x[19] = 2;
        jump(s, parser_ret);
        return true;
    }
    // Emulate the instruction under the breakpoint: ldrb w9, [sp, #0x1f]
    s->__x[9] = last;
    jump(s, arm_thread_state64_get_pc(*s) + 4);
    return true;
}
