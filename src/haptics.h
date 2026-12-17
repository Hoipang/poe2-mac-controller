// Rumble: the game's haptics, routed to the controllers.
//
// The game plays haptic events (Data/Balance/HapticEvents.dat: skills, hits, menus, the low-life heartbeat) through a
// haptics object owned by the local players' input object, with one haptic device per local player. Each event row
// names an audio clip that the Windows Xbox device turns into two-motor rumble. The Mac build never creates that
// haptics object, so every event stops at a null check. This creates it, with devices that pass every call to the copy
// of the Windows Xbox device (xdev.h), which drives the motors through Steam Input. Everything else (which events play, when, the haptics settings: on/off,
// intensity, per-category toggles) stays the game's own code.
//
// Layout (each offset is checked at load against the game's code, resolver.h):
//   players' input object +0x630: haptics object (allocated with the game's operator new: the game deletes it)
//   haptics object +0x00/+0x10/+0x20: cached rows {row *, refcount *} (heartbeat, hit medium, hit big), +0x30/+0x38:
//     devices of players 0 and 1, +0x40/+0x44 DualSense / Xbox volume (floats, as on Windows)
//   device: vtable at +0, float intensity scale at +8; vtable +0x08 deleting destructor, +0x20 play(row, params),
//     +0x28 update(row, intensity, pan), +0x30 stop(row), +0x38 stop all (called as (1) then (0))
//   row (packed, as in the file): see xdev.h
#pragma once
#include <mach/mach.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Slid addresses: the game's operator new, the controller assignment singleton and its guard byte, and the first
// instruction word of the player tick (a stack allocation that the breakpoint handler performs itself).
bool haptics_init(void *(*game_new)(size_t), uint64_t pad_guard, uint64_t pad_obj, uint32_t tick_first_word);

// Breakpoint handler at the player tick's entry (x0 = the players' input object): creates the haptics object when the
// game has none. Runs while the game thread is stopped, so the store cannot race with it.
bool gate_player_tick(arm_thread_state64_t *s);

unsigned haptics_installs(void);  // haptics objects created so far
bool haptics_alive(void);         // one we created is still in use (the game hasn't deleted it)
