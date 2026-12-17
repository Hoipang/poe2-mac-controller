// area panel fix: a bug in the game that controller mode reaches.
//
// The in-area panel (made on entering the world and on every area change) keeps the selected object as a pointer and
// a number, written together under the panel's mutex; number 125 means "nothing selected" with pointer 0. Its
// constructor writes the number (125) but never the pointer, so the pointer keeps whatever the allocator's memory held.
// In controller mode, opening the inventory reads that pointer and the game crashes (EXC_BAD_ACCESS in the draw path).
//
// A breakpoint on the constructor's own store of the number performs that store, writes 0 to the pointer next to it,
// as the game's reset does, and continues. The panel is not yet visible to any other code then, so no lock is needed.
#pragma once
#include <mach/mach.h>
#include <stdbool.h>
#include <stdint.h>

bool gate_panel(arm_thread_state64_t *s);
uint64_t panel_made(void);     // panels constructed since launch
uint64_t panel_cleared(void);  // of them, how many had a leftover (non-zero) pointer
