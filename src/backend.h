// The game's controller manager, filled in. On the Mac the manager's vtable slots 3..13 are stubs that report no
// devices; this replaces them with a working backend on top of pads.h:
//   [7]  update       per frame (any thread): announces connected/disconnected devices to the manager's listeners
//   [9]  devices      std::vector<uint32_t> of device ids, returned via x8, memory from the game's allocator
//   [10] connected    bool (self, const uint32_t *id)
//   [11] caps         {int32 type; bool valid} in x0: button icon type (1 Xbox, 2 PlayStation)
//   [12] state        29 bytes via x8: engine state (pads.h) + [28] valid
//   [13] light        bool (self, const uint32_t *id, uint32_t color): light bar in the player's color (bit 24 set:
//                     0xBBGGRR in the low 24 bits; 0: the controller left the player)
//   [3..6], [8]       no-ops, as in the stubs ([5] begins a frame, [3] links the manager: nothing to do here)
// Everything else (assigning controllers to players, switching the input mode, the UI) is the game's own code.
#pragma once
#include <stdbool.h>
#include <stdint.h>

#define BACKEND_SLOTS 11  // slots 3..13

// Slid addresses. expected: the current values of slots 3..13 (the stubs); nothing is written unless all match.
bool backend_install(uint64_t vtable, const uint64_t expected[BACKEND_SLOTS], uint64_t game_alloc);
