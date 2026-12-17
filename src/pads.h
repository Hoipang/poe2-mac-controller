// Controllers, in the game engine's state format, read through Steam Input (steam_input.h): Steam's drivers support
// Xbox, PlayStation, Switch, Steam and generic controllers, with the player's Steam controller settings applied.
//
// Engine state (28 bytes), as the game's controller manager returns it:
//   [0]  bits: D-pad up 0x01, down 0x02, left 0x04, right 0x08, Start 0x10, Back 0x20, L3 0x40, R3 0x80
//   [1]  bits: LB 0x01, RB 0x02, A 0x04, B 0x08, X 0x10, Y 0x20, LT 0x40, RT 0x80 (trigger pressed from 30/255)
//   [4]  float left stick x, [8] y (up positive), [12] right stick x, [16] y, [20] LT, [24] RT (0..1)
// Device ids are slot + 1 (1..PAD_MAX); a controller keeps its id while connected and gets it back on reconnect.
#pragma once
#include <stdbool.h>
#include <stdint.h>

#define PAD_MAX 4
enum { PAD_TYPE_XBOX = 1, PAD_TYPE_PLAYSTATION = 2 };

void pads_start(void);                          // main thread, once
void pads_poll(void);                           // once per game frame (the controller manager's update)
uint64_t pads_steam_handle(uint32_t id);        // Steam Input handle behind an id, 0 if none
unsigned pads_live_mask(void);                  // connected controllers: bit (id - 1)
bool pads_state(uint32_t id, uint8_t out[28]);  // false if no such controller
int pads_type(uint32_t id);                     // button icons for the game; 0 if no such controller
bool pads_has_light(uint32_t id);               // has a light bar (DualSense, DualShock 4)
void pads_set_light(uint32_t id, float r, float g, float b);  // 0..1, on the game's thread
