// The adaptive-trigger probe (triggers.c): records the request and skips the call to the empty function.
#include <stdio.h>
#include <string.h>

#include "triggers.h"

static int fails;
#define CHECK(c, ...) do { bool ok_ = (c); printf("  %s ", ok_ ? "ok  " : "FAIL"); printf(__VA_ARGS__); printf("\n"); fails += !ok_; } while (0)

int main(void) {
    printf("triggers\n");
    static uint8_t effect[64] __attribute__((aligned(8)));
    for (int i = 0; i < 64; i++) effect[i] = (uint8_t)i;
    struct { uint32_t id; uint8_t valid; } pad = {3, 1};
    const uint64_t site = 0x100824b64;
    triggers_init(site);
    arm_thread_state64_t s;
    memset(&s, 0, sizeof s);
    arm_thread_state64_set_pc_fptr(s, (void *)site);
    s.__x[1] = (uint64_t)&pad; s.__x[2] = (uint64_t)effect; s.__x[3] = 2; s.__x[4] = 0x1234;
    CHECK(gate_trigger(&s), "handles its breakpoint");
    CHECK((uint64_t)arm_thread_state64_get_pc(s) == site + 4, "skips the call (pc + 4)");
    arm_thread_state64_set_pc_fptr(s, (void *)site);
    s.__x[2] = 7;  // not a pointer
    gate_trigger(&s);
    arm_thread_state64_set_pc_fptr(s, (void *)(site + 8));
    CHECK(!gate_trigger(&s), "ignores other addresses");
    trigger_req_t r[100];
    int n = triggers_take(r, 4);
    CHECK(n == 2, "two requests recorded");
    CHECK(n >= 1 && r[0].pad == 3 && r[0].mode == 2 && r[0].intensity == 0x34 && r[0].readable && r[0].bytes[5] == 5,
          "pad id, mode, intensity byte and the effect bytes");
    CHECK(n == 2 && !r[1].readable && r[1].arg == 7, "a non-pointer argument is recorded, not read");
    CHECK(triggers_take(r, 4) == 0, "taken once");
    for (int i = 0; i < 100; i++) { arm_thread_state64_set_pc_fptr(s, (void *)site); gate_trigger(&s); }
    CHECK(triggers_take(r, 4) == 4 && triggers_take(r, 100) == 60, "a full ring drops new requests instead of blocking");
    printf(fails ? "%d FAILED\n" : "all passed\n", fails);
    return fails != 0;
}
