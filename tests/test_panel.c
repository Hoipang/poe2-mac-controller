// area panel fix: a stand-in for the game's panel constructor, with the same two instructions (mov w9, #0x7d;
// str w9, [x19, #0x630]) and garbage in the selection pointer, run through a real hardware breakpoint.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../src/hwbp.h"
#include "../src/panel.h"

static int fails;
#define CHECK(c, ...) do { if (c) { printf("  ok   "); } else { printf("  FAIL "); fails++; } printf(__VA_ARGS__); printf("\n"); } while (0)
static void say(const char *fmt, ...) { (void)fmt; }

// x0 = panel. Writes 7 at +0x620 after the breakpoint site, so the test sees that execution went on past it.
__attribute__((naked, noinline)) static void ctor(uint8_t *panel) {
    __asm__ volatile(
        "stp x19, x20, [sp, #-16]!\n"
        "mov x19, x0\n"
        "mov w9, #0x7d\n"
        ".globl _ctor_site\n"
        "_ctor_site:\n"
        "str w9, [x19, #0x630]\n"
        "mov x10, #7\n"
        "str x10, [x19, #0x620]\n"
        "ldp x19, x20, [sp], #16\n"
        "ret\n");
}
extern char ctor_site[];

int main(void) {
    printf("area panel fix\n");
    uint64_t addr[1] = {(uint64_t)ctor_site};
    hwbp_handler fn[1] = {gate_panel};
    if (!hwbp_install(addr, fn, 1, say)) { printf("  FAIL breakpoint install\n"); return 1; }
    uint8_t *p = malloc(0x690);
    memset(p, 0xA5, 0x690);  // leftover data, as the allocator may hand out
    ctor(p);
    uint32_t number; uint64_t sel, after;
    memcpy(&number, p + 0x630, 4); memcpy(&sel, p + 0x628, 8); memcpy(&after, p + 0x620, 8);
    CHECK(number == 125, "the constructor's own store still happens (number %u)", number);
    CHECK(sel == 0, "the leftover selection pointer is cleared (%#llx)", (unsigned long long)sel);
    CHECK(after == 7, "execution continues past the breakpoint");
    CHECK(panel_made() == 1 && panel_cleared() == 1 && hwbp_hits(0) == 1, "counted: made %llu, cleared %llu",
          (unsigned long long)panel_made(), (unsigned long long)panel_cleared());
    memset(p, 0, 0x690);
    ctor(p);
    CHECK(panel_made() == 2 && panel_cleared() == 1, "an already zero pointer is not counted as cleared");
    printf(fails ? "%d FAILED\n" : "all passed\n", fails);
    free(p);
    return fails != 0;
}
