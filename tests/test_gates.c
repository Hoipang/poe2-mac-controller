// Unit tests for the gate handlers, on synthetic register state and a fake stack frame.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#include "../src/gates.h"

static int failures;
#define CHECK(c, ...) do { if (c) printf("  ok   " __VA_ARGS__); else { printf("  FAIL " __VA_ARGS__); failures++; } printf("\n"); } while (0)

#define BP 0x10207AE4CULL
#define RET 0x10207AECCULL

// Lays out a libc++ std::wstring at frame+8, as the game's parser has it.
static void put_wstring(uint8_t *frame, const wchar_t *v, wchar_t **heap) {
    uint8_t *str = frame + 8;
    memset(str, 0, 24);
    size_t n = wcslen(v);
    if (n <= 4) {  // short: inline, size in the last byte
        memcpy(str, v, n * sizeof(wchar_t));
        str[23] = (uint8_t)n;
    } else {       // long: pointer, size, capacity with the top bit set
        *heap = calloc(n + 1, sizeof(wchar_t));
        wmemcpy(*heap, v, n);
        uint64_t sz = n, cap = (n + 1) | (1ULL << 63);
        memcpy(str, heap, 8); memcpy(str + 8, &sz, 8); memcpy(str + 16, &cap, 8);
    }
}

static arm_thread_state64_t at(uint64_t pc, uint64_t sp) {
    arm_thread_state64_t s;
    memset(&s, 0, sizeof s);
    arm_thread_state64_set_pc_fptr(s, (void *)pc);
    arm_thread_state64_set_sp(s, sp);
    s.__x[19] = 0x1111;
    s.__x[9] = 0x2222;
    return s;
}

int main(void) {
    printf("gates\n");
    gates_init(RET);
    _Alignas(16) uint8_t frame[64];

    // SUPPORT
    for (int m = 0; m < 6; m++) {
        arm_thread_state64_t s = at(0x10207AF20, (uint64_t)frame);
        arm_thread_state64_set_lr_fptr(s, (void *)0x100814710ULL);
        s.__x[0] = 0xABCD00000000ULL | (uint64_t)m;  // only w0 (the low 32 bits) is the argument
        gate_support(&s);
        int want = m == 1 || m == 2 || m == 4;
        CHECK(s.__x[0] == (uint64_t)want && arm_thread_state64_get_pc(s) == 0x100814710ULL,
              "support(%d) -> %d, returns to lr", m, want);
    }

    // PARSER
    struct { const wchar_t *v; bool gp; } cases[] = {
        {L"gamepad", true}, {L"mouse_and_keyboard", false}, {L"wasd", false}, {L"none", false},
        {L"touch", false}, {L"gamepadx", false}, {L"Gamepad", false}, {L"", false},
    };
    for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
        wchar_t *heap = NULL;
        put_wstring(frame, cases[i].v, &heap);
        arm_thread_state64_t s = at(BP, (uint64_t)frame);
        gate_parser(&s);
        if (cases[i].gp)
            CHECK(s.__x[19] == 2 && arm_thread_state64_get_pc(s) == RET, "parser(\"%ls\") -> 2 via return path", cases[i].v);
        else
            CHECK(s.__x[19] == 0x1111 && s.__x[9] == frame[8 + 23] && arm_thread_state64_get_pc(s) == BP + 4,
                  "parser(\"%ls\") unchanged: ldrb emulated, continues", cases[i].v);
        free(heap);
    }
    printf(failures ? "%d FAILED\n" : "all passed\n", failures);
    return failures != 0;
}
