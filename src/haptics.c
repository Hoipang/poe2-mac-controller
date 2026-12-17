// Rumble: see haptics.h.
#include "haptics.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#include "pads.h"
#include "stats.h"
#include "xdev.h"

enum {
    PLAYER_HAPTICS = 0x630,
    HAPTICS_ROWS = 0x00, HAPTICS_NROWS = 3, HAPTICS_DEVICES = 0x30, HAPTICS_VOLUME = 0x40, HAPTICS_SIZE = 0x50,
    ROW_STRENGTH = 0x14, ROW_LOOP = 0x18, ROW_CATEGORY = 0x19, ROW_MS = 0x1d, ROW_LOW = 0x21, ROW_HIGH = 0x25, ROW_SIZE = 0x29,
    PAD_TABLE = 0x280,
};

typedef struct { const uint8_t *row; void *ref; } row_handle_t;     // the game's handle to a HapticEvents row
typedef struct { float intensity, pan; uint64_t reserved; } params_t;  // play parameters (pan: cos of the angle)

typedef struct {
    const uint64_t *vt;    // +0
    float scale;           // +8: read by the game, multiplies the intensity it passes
    uint32_t player;       // +12
    _Atomic uint32_t pad;  // controller that got the last effect (to stop it there if the assignment changes)
} device_t;

static void *(*game_new)(size_t);
static const _Atomic uint8_t *pad_guard;
static const uint64_t *pad_obj;
static uint32_t tick_frame;  // bytes the player tick's first instruction subtracts from sp
static _Atomic unsigned installs, deletes;

unsigned haptics_installs(void) { return atomic_load(&installs); }
bool haptics_alive(void) { return atomic_load(&installs) > atomic_load(&deletes); }

// The controller assigned to a local player, as the game's own lookup reads it (resolver.h: PLAYER_PAD_LOOKUP).
static uint32_t pad_of(uint32_t player) {
    if (player > 1 || !pad_obj || !atomic_load_explicit(pad_guard, memory_order_acquire)) return 0;
    const uint64_t *table = (const uint64_t *)pad_obj[PAD_TABLE / 8];
    if (!table) return 0;
    uint64_t e = table[player];  // {u32 id, u8 valid}
    return (e & 0xFF00000000ULL) ? (uint32_t)e : 0;
}

static void play(device_t *d, const row_handle_t *h, float intensity, float pan) {
    uint32_t pad = pad_of(d->player);
    if (!h || !pad) return;
    atomic_store(&d->pad, pad);
    STAT(ST_RUMBLE_OUT);
    xd_play(pad, h->row, intensity, pan);
}

static void stop(device_t *d, const uint8_t *row) {  // row NULL: whatever plays
    uint32_t now = pad_of(d->player), last = atomic_load(&d->pad);
    xd_stop(now, row);
    if (last != now) xd_stop(last, row);
}

// ---------- The device's virtual methods (called by the game, on its threads) ----------
static device_t *dv_dtor(device_t *d) { stop(d, NULL); return d; }
static void dv_delete(device_t *d) {
    STAT(ST_HAPTIC_DEVICE_FREED);
    stop(d, NULL);
    if (d->player == 0) atomic_fetch_add(&deletes, 1);  // the game deleted the haptics object (one call per device)
    free(d);
}
static uint64_t dv_nop(device_t *d) { (void)d; return 0; }
static void dv_play(device_t *d, const row_handle_t *h, const params_t *p) {
    STAT(ST_HAPTIC_PLAY);
    play(d, h, p ? p->intensity : 1.0f, p ? p->pan : 0.0f);
}
static void dv_update(device_t *d, const row_handle_t *h, float intensity, float pan) {
    STAT(ST_HAPTIC_UPDATE);
    uint32_t pad = atomic_load(&d->pad);
    if (h && pad) xd_update(pad, h->row, intensity, pan);
}
static void dv_stop(device_t *d, const row_handle_t *h) { STAT(ST_HAPTIC_STOP); if (h && h->row) stop(d, h->row); }
// The Windows device's matching command stops the running effect if its row is in the given category; the game calls
// it with 1 (combat) and 0 (skills) when the player's situation resets.
static void dv_stop_all(device_t *d, int32_t category) {
    STAT(ST_HAPTIC_STOP_ALL);
    uint32_t pad = pad_of(d->player), last = atomic_load(&d->pad);
    xd_stop_category(pad, category);
    if (last != pad) xd_stop_category(last, category);
}

// Slots past +0x38 are not called by this build; they are filled so that a stray call returns instead of jumping
// through garbage.
static const uint64_t device_vt[16] = {
    (uint64_t)dv_dtor, (uint64_t)dv_delete, (uint64_t)dv_nop, (uint64_t)dv_nop,
    (uint64_t)dv_play, (uint64_t)dv_update, (uint64_t)dv_stop, (uint64_t)dv_stop_all,
    (uint64_t)dv_nop, (uint64_t)dv_nop, (uint64_t)dv_nop, (uint64_t)dv_nop,
    (uint64_t)dv_nop, (uint64_t)dv_nop, (uint64_t)dv_nop, (uint64_t)dv_nop,
};

// The haptics object's cached rows, as the Windows build's constructor fills them (by row Id from
// Data/Balance/HapticEvents.dat): 0 HapticsCombatLifeHeartbeat, 1 HapticsCombatHitMedium, 2 HapticsCombatHitBig. The
// game plays them from the object (the heartbeat without a null check, so the rows must exist). The values are those
// of the reference build's data; only the rumble fields are read, by these devices.
#define W(s) ((const uint32_t *)U##s)  // UTF-32 literal, as the game's wchar_t strings
static uint8_t cached_rows[3][48];
static void make_row(uint8_t *row, const uint32_t *idw, const uint32_t *clip, int32_t priority, float strength, bool loop,
                     int32_t ms, float low, float high) {
    const uint64_t id = (uint64_t)idw, path = (uint64_t)clip;
    const int32_t category = 1;  // combat
    memcpy(row + 0x00, &id, 8);
    memcpy(row + 0x08, &path, 8);
    memcpy(row + 0x10, &priority, 4);
    memcpy(row + ROW_STRENGTH, &strength, 4);
    row[ROW_LOOP] = loop;
    memcpy(row + ROW_CATEGORY, &category, 4);
    memcpy(row + ROW_MS, &ms, 4);
    memcpy(row + ROW_LOW, &low, 4);
    memcpy(row + ROW_HIGH, &high, 4);
}
static void make_cached_rows(void) {
    make_row(cached_rows[0], W("HapticsCombatLifeHeartbeat"), W("Audio/Haptics/HapticsCombatLifeHeartbeat.wav"), 100, 0.75f, true, 120, 0.10f, 0.10f);
    make_row(cached_rows[1], W("HapticsCombatHitMedium"), W("Audio/Haptics/HapticsCombatHitMedium.wav"), 8, 0.65f, false, 120, 0.40f, 0.01f);
    make_row(cached_rows[2], W("HapticsCombatHitBig"), W("Audio/Haptics/HapticsCombatHitBig.wav"), 9, 0.75f, false, 120, 0.54f, 0.66f);
}

static device_t *new_device(uint32_t player) {
    device_t *d = calloc(1, sizeof *d);
    if (d) { d->vt = device_vt; d->scale = 1.0f; d->player = player; }
    return d;
}

bool haptics_init(void *(*alloc)(size_t), uint64_t guard, uint64_t obj, uint32_t first) {
    // sub sp, sp, #imm (imm12, unshifted): the only instruction the handler has to perform itself
    if (!alloc || !guard || !obj || (first & 0xFFC003FF) != 0xD10003FF) return false;
    game_new = alloc;
    pad_guard = (const _Atomic uint8_t *)guard;
    pad_obj = (const uint64_t *)obj;
    tick_frame = (first >> 10) & 0xFFF;
    make_cached_rows();
    return true;
}

bool gate_player_tick(arm_thread_state64_t *s) {
    uint8_t *players = (uint8_t *)s->__x[0];
    uint64_t *slot = players ? (uint64_t *)(players + PLAYER_HAPTICS) : NULL;
    if (slot && !*slot && game_new) {
        device_t *d0 = new_device(0), *d1 = new_device(1);
        uint8_t *h = d0 && d1 ? game_new(HAPTICS_SIZE) : NULL;
        if (h) {
            memset(h, 0, HAPTICS_SIZE);
            for (int i = 0; i < HAPTICS_NROWS; i++) ((row_handle_t *)(h + HAPTICS_ROWS))[i].row = cached_rows[i];
            ((device_t **)(h + HAPTICS_DEVICES))[0] = d0;
            ((device_t **)(h + HAPTICS_DEVICES))[1] = d1;
            // DualSense and Xbox volume (Windows: GlobalAudioConfig HapticsVolumeAdjust* x 0.001, both 1.0)
            const float one = 1.0f;
            memcpy(h + HAPTICS_VOLUME, &one, 4);
            memcpy(h + HAPTICS_VOLUME + 4, &one, 4);
            *slot = (uint64_t)h;
            atomic_fetch_add(&installs, 1);
        } else {
            free(d0);
            free(d1);
        }
    }
    // Perform the first instruction (sub sp, sp, #frame) and continue after it.
    arm_thread_state64_set_sp(*s, arm_thread_state64_get_sp(*s) - tick_frame);
    arm_thread_state64_set_pc_fptr(*s, (void *)(arm_thread_state64_get_pc(*s) + 4));
    return true;
}
