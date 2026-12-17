// Controllers: see pads.h.
#import "pads.h"

#import <Foundation/Foundation.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#import "log.h"
#include "stats.h"
#include "steam_input.h"
#include "xdev.h"

// One seat per player id (seat i is id i + 1).
typedef struct {
    bool live;
    uint64_t handle;      // Steam Input handle while live
    int steam_type;       // Steam's controller type
    int icons;            // PAD_TYPE_*
    uint8_t state[28];    // latest engine-format state
    char label[64];       // for the log
    // Kept after a disconnect, so a controller that comes back gets the same seat (and the same player):
    uint64_t last_handle;
    char last_model[48];
    bool used;
} seat_t;

static seat_t seats[PAD_MAX];  // guarded by seats_lock
static os_unfair_lock seats_lock = OS_UNFAIR_LOCK_INIT;

static seat_t *seat_for(uint32_t id) {  // under seats_lock: the seat of a connected id, or NULL
    if (id < 1 || id > PAD_MAX) return NULL;
    seat_t *s = &seats[id - 1];
    return s->live ? s : NULL;
}

unsigned pads_live_mask(void) {
    unsigned mask = 0;
    os_unfair_lock_lock(&seats_lock);
    for (int i = 0; i < PAD_MAX; i++) mask |= (unsigned)seats[i].live << i;
    os_unfair_lock_unlock(&seats_lock);
    return mask;
}

bool pads_state(uint32_t id, uint8_t out[28]) {
    os_unfair_lock_lock(&seats_lock);
    const seat_t *s = seat_for(id);
    if (s) memcpy(out, s->state, sizeof s->state);
    os_unfair_lock_unlock(&seats_lock);
    return s != NULL;
}

int pads_type(uint32_t id) {
    os_unfair_lock_lock(&seats_lock);
    const seat_t *s = seat_for(id);
    const int icons = s ? s->icons : 0;
    os_unfair_lock_unlock(&seats_lock);
    return icons;
}

bool pads_has_light(uint32_t id) {
    os_unfair_lock_lock(&seats_lock);
    const seat_t *s = seat_for(id);
    const bool has = s && si_type_has_light(s->steam_type);
    os_unfair_lock_unlock(&seats_lock);
    return has;
}

uint64_t pads_steam_handle(uint32_t id) {
    os_unfair_lock_lock(&seats_lock);
    const seat_t *s = seat_for(id);
    const uint64_t h = s ? s->handle : 0;
    os_unfair_lock_unlock(&seats_lock);
    return h;
}

// On the game's thread (the controller manager's light call), like every other Steam Input call.
void pads_set_light(uint32_t id, float r, float g, float b) {
    const uint64_t h = pads_steam_handle(id);
    if (h) si_set_light(h, (uint8_t)(r * 255), (uint8_t)(g * 255), (uint8_t)(b * 255));
}

// Under seats_lock: the best free seat for a newly seen controller. Preference: the seat this very controller had
// (same Steam handle), then one a controller of the same model had, then a never used one, then any free one.
static int pick_seat(uint64_t handle, const char *model) {
    int best = -1, best_score = -1;
    for (int i = 0; i < PAD_MAX; i++) {
        const seat_t *s = &seats[i];
        if (s->live) continue;
        int score = 0;
        if (s->used && s->last_handle == handle) score = 3;
        else if (s->used && !strcmp(s->last_model, model)) score = 2;
        else if (!s->used) score = 1;
        if (score > best_score) { best = i; best_score = score; }
    }
    return best;
}

void pads_start(void) {
    pg_log("controllers: Steam Input");
}

// ---------- Steam Input ----------
// Called once per game frame, on the game's thread.
static void poll_once(void) {
    si_pad_t sp[SI_MAX];
    int n = si_poll(sp, SI_MAX);
    static int last_n = -2;
    static uint64_t since;  // when the controller count last changed (frames are timed with the uptime clock)
    static bool hinted;
    uint64_t t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (n != last_n) {
        if (n < 0 && last_n == -2) pg_log("steam input: waiting for Steam");
        else if (n >= 0) pg_log("steam input: %d controller%s", n, n == 1 ? "" : "s");
        last_n = n;
        since = t;
    }
    // Steam reports no controller for long: most often Steam Input is off for the game. Said once, in the log.
    if (!hinted && n <= 0 && since && t - since > 30ull * 1000000000ull) {
        hinted = true;
        pg_log(n < 0 ? "steam input: still unavailable after 30 s: is the game started from Steam?"
                     : "steam input: no controller for 30 s. If one is connected, turn Steam Input on for the game: "
                       "Steam > Path of Exile 2 > Properties > Controller > Enable Steam Input");
    }
    char left[PAD_MAX][64], joined[PAD_MAX][64];
    int nleft = 0, njoined = 0;
    const int count = n > 0 ? n : 0;
    os_unfair_lock_lock(&seats_lock);
    // Departures: a live seat whose handle Steam no longer lists.
    for (int i = 0; i < PAD_MAX; i++) {
        seat_t *s = &seats[i];
        if (!s->live) continue;
        int k = 0;
        while (k < count && sp[k].handle != s->handle) k++;
        if (k < count) continue;
        strlcpy(left[nleft++], s->label, sizeof left[0]);
        s->live = false;
        s->handle = 0;
        memset(s->state, 0, sizeof s->state);
    }
    // Arrivals and state: every controller Steam lists.
    for (int k = 0; k < count; k++) {
        seat_t *s = NULL;
        for (int i = 0; i < PAD_MAX && !s; i++) if (seats[i].live && seats[i].handle == sp[k].handle) s = &seats[i];
        if (!s) {
            const char *model = si_type_name(sp[k].steam_type);
            const int i = pick_seat(sp[k].handle, model);
            if (i < 0) continue;  // all seats taken
            s = &seats[i];
            s->live = s->used = true;
            s->handle = s->last_handle = sp[k].handle;
            s->steam_type = sp[k].steam_type;
            s->icons = si_type_playstation(sp[k].steam_type) ? PAD_TYPE_PLAYSTATION : PAD_TYPE_XBOX;
            strlcpy(s->last_model, model, sizeof s->last_model);
            snprintf(s->label, sizeof s->label, "%s (Steam Input)", model);
            if (njoined < PAD_MAX) strlcpy(joined[njoined++], s->label, sizeof joined[0]);
        }
        memcpy(s->state, sp[k].state, sizeof s->state);
    }
    os_unfair_lock_unlock(&seats_lock);
    for (int k = 0; k < nleft; k++) pg_log("controller disconnected: %s", left[k]);
    for (int k = 0; k < njoined; k++) pg_log("controller connected: %s", joined[k]);
    xd_frame();
}

void pads_poll(void) {  // the game's thread, once per frame: timed for the status line
    uint64_t t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    poll_once();
    stat_time(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t);
}
