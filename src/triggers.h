// Adaptive triggers: a probe, not the feature yet.
//
// The game computes a trigger effect for a player and hands it to the platform layer (inside PAD_USER: a call with
// x1 = &{u32 pad id, u8 valid}, x2 = the effect, w3 = 0 off / 1 / 2, w4 = intensity). On the Mac that call goes to a
// shared empty function (`ret`), so the effect is dropped. Which bytes of the effect mean what (start, end, strength,
// mode) can't be told from the Mac code alone, and the Windows build sends it to a DualSense HID writer without
// symbols. This breakpoint records each request (with the 32 bytes at x2 when x2 is readable memory) and skips the
// empty call, so a first play session shows the format; nothing is sent to the controller.
#pragma once
#include <mach/mach.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    uint32_t pad, mode, intensity;
    uint64_t arg;           // x2 as passed
    bool readable;
    uint8_t bytes[32];      // at x2, if readable
} trigger_req_t;

// call_site: the instruction that calls the empty function (checked by the resolver to be a BL to `ret`).
void triggers_init(uint64_t call_site);
bool gate_trigger(arm_thread_state64_t *s);
// Copies requests not taken yet (oldest first), at most max. Main thread.
int triggers_take(trigger_req_t *out, int max);
