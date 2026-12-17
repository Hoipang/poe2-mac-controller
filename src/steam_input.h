// Controllers through Steam Input (the game's own libsteam_api).
//
// The Mac game never calls Steam Input. This module does, with an action manifest of its own (steam_input/manifest.vdf
// next to the library): one action set, "Gamepad", whose actions mirror a standard gamepad. Steam reads the
// controller with its own drivers (Xbox, PlayStation, Switch Pro, Steam Deck, generic pads), applies the player's Steam
// settings (remapping, Nintendo button layout, gyro), and reports the actions; this module turns them into the game
// engine's 28-byte state (pads.h). Call si_poll from one thread only (the game's per-frame controller update).
#pragma once
#include <stdbool.h>
#include <stdint.h>

#define SI_MAX 16

typedef struct {
    uint64_t handle;    // Steam's InputHandle_t: stable while the controller stays connected
    int steam_type;     // ESteamInputType
    uint8_t state[28];  // engine format (pads.h)
} si_pad_t;

// Polls Steam Input. Returns the number of controllers (0..max), or -1 while Steam Input is not available (Steam not
// initialised by the game yet, the functions missing, or the manifest refused).
int si_poll(si_pad_t *out, int max);
const char *si_type_name(int steam_type);
bool si_type_playstation(int steam_type);
bool si_type_has_light(int steam_type);
void si_set_light(uint64_t handle, uint8_t r, uint8_t g, uint8_t b);
void si_rumble(uint64_t handle, uint16_t left, uint16_t right);
uint64_t si_presses(void);  // button presses Steam has delivered, all controllers (diagnostics)
