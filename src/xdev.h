// The game's Xbox haptics device, as the Windows build implements it (it is missing from the Mac build), driving the
// two rumble motors of controllers read through Steam Input.
//
// Reconstructed from the Windows client (PathOfExile.exe 1.0.0.5.2: the XInput haptics device and its rumble thread):
//  - Each HapticEvents row names an audio clip (Audio/Haptics/*.wav, 4 channels, 16-bit). Its 4th channel becomes two
//    motor envelopes: the clip is cut into frames at the row's output rate (row +0x1d, clamped to 10..120 Hz); in each
//    frame the peaks of smooth samples feed the heavy (left) motor and the peaks of sudden jumps (> 0.1 between
//    neighbouring samples) the light (right) motor, both through a smoothing filter whose speed is the row's +0x21
//    value; the row's +0x25 value is a gate below which a motor stays off.
//  - One effect plays per device. A new one replaces it only with a higher priority (row +0x10), or an equal priority
//    and at least the same level (intensity x row strength +0x14). Replaying the running effect restarts it.
//  - Motor speed = envelope x level x (1 + |pan|) for the heavy motor, x (1 - |pan|) for the light one, clamped to
//    0..1. The envelope is stepped through at the output rate; at its end a looping row (+0x18) restarts, others stop.
//  - Stop takes a row (or none: any); stop-category stops the running effect if its row is in that category (+0x19).
// The clips are read from the game's own data at start (src/bundles.c, with the game's own decompressor): each row's
// clip, 4th channel. A clip in another format, or missing, plays nothing, as on Windows.
#pragma once
#include <stdbool.h>
#include <stdint.h>

#include "bundles.h"

// Reads the clips from the game's data (<game folder>/Bundles2) in the background; once.
void xd_start_game(const char *game_dir, gb_decompress_fn decompress, gb_memsize_fn memsize);
void xd_start(void);  // tests: clips from the WAV folder POE2_CONTROLLER_HAPTICS_DIR instead
void xd_play(uint32_t pad, const uint8_t *row, float intensity, float pan);
void xd_update(uint32_t pad, const uint8_t *row, float intensity, float pan);
void xd_stop(uint32_t pad, const uint8_t *row);  // NULL: whatever is playing
void xd_stop_category(uint32_t pad, int32_t category);
void xd_frame(void);  // once per game frame, on the controller update's thread: sends the motor speeds
unsigned xd_clips(void);  // clips loaded
const int16_t *xd_clip(const char *path, int *n, int *rate);  // a loaded clip's samples (for tests)

// For tests: the envelope of a clip (mono 16-bit samples) for a row's parameters; returns the number of frames.
int xd_envelope(const int16_t *x, int n, int sample_rate, int out_hz, float smooth, float gate, uint16_t *left, uint16_t *right, int max);
