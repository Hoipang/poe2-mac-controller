// Controller manager backend: see backend.h.
#include "backend.h"

#include <pthread.h>
#include <stdatomic.h>
#include <string.h>

#include "log.h"
#include "pads.h"
#include "patch.h"
#include "stats.h"

// Manager and listener-record offsets, each confirmed against the game's code at load (resolver.h: PADMGR_ON,
// PADMGR_OFF, LSN_SIZE, LSN_CALL).
enum {
    ON_CONNECT_LIST = 0x08,     // the manager's "device connected" listeners
    ON_DISCONNECT_LIST = 0x88,  // the manager's "device disconnected" listeners
    RECORD_SIZE_FN = 0x10,      // listener record vtable: its byte size
    RECORD_NOTIFY_FN = 0x20,    // listener record vtable: the callback
};

// Results the game expects from the manager's methods (arm64 C ABI: structs over 16 bytes come back through x8).
typedef struct { uint32_t *first, *last, *capacity; } id_vector_t;  // std::vector<uint32_t>
typedef struct { uint8_t bytes[28]; uint8_t ok; } sample_t;          // engine state (pads.h) + valid flag
typedef struct { int32_t icons; uint8_t ok, unused[3]; } info_t;    // button icon set + valid flag

typedef void *(*game_alloc_t)(int tag, uint64_t size, uint64_t align, int a4, int a5);
static game_alloc_t game_alloc;

// Ids whose connection the game's listeners have been told about (bit id - 1). A controller exists for the game
// from its announcement until its disconnection is announced.
static _Atomic unsigned told;
static pthread_mutex_t frame_lock = PTHREAD_MUTEX_INITIALIZER;

// First-time events per controller id, for the log: what the game does with a controller it was told about.
static bool said_listed, said_connected[PAD_MAX + 1], said_input[PAD_MAX + 1], said_light[PAD_MAX + 1];
#define ONCE(flag, ...) do { if (!(flag)) { (flag) = true; pg_log(__VA_ARGS__); } } while (0)

static bool known_to_game(const uint32_t *id) {
    if (!id || *id < 1 || *id > PAD_MAX) return false;
    return (atomic_load(&told) & pads_live_mask() & (1u << (*id - 1))) != 0;
}

// Calls every record of a listener list with an id, as the game's own dispatcher does (INPUT_MODE_SET): while it
// runs, the list's head word points at a frame {list, next record, previous head} that the game updates if a
// listener removes records or the whole list; a record with a null vtable ends the list.
typedef struct { uint64_t *list; uint8_t *next; uint64_t prev_head; } dispatch_frame_t;

static void broadcast(uint8_t *list_addr, uint32_t id) {
    uint64_t *head = (uint64_t *)list_addr;
    dispatch_frame_t fr = {.list = head, .next = (uint8_t *)head[1], .prev_head = head[0]};
    head[0] = (uint64_t)&fr;
    while (fr.next) {
        uint8_t *record = fr.next;
        const uint64_t *vt = *(const uint64_t **)record;
        if (!vt) { fr.list[0] = fr.prev_head; return; }  // end of the list: the head word gets its value back
        int64_t (*size_of)(void *) = (int64_t (*)(void *))vt[RECORD_SIZE_FN / 8];
        void (*notify)(void *, uint32_t) = (void (*)(void *, uint32_t))vt[RECORD_NOTIFY_FN / 8];
        fr.next = record + size_of(record);
        notify(record, id);
    }
    // next is null: a listener destroyed the list, so there is no head word to give back.
}

// [7] update: report at most one change per frame, connections before disconnections.
static void on_update(uint8_t *mgr) {
    STAT(ST_MGR_UPDATE);
    if (pthread_mutex_trylock(&frame_lock) != 0) return;  // already running on another thread
    pads_poll();
    const unsigned live = pads_live_mask(), seen = atomic_load(&told);
    const unsigned joined = live & ~seen, left = seen & ~live;
    const unsigned pending = joined ? joined : left;
    if (pending) {
        const int slot = __builtin_ctz(pending);
        atomic_fetch_xor(&told, 1u << slot);
        STAT(joined ? ST_ANNOUNCE_ON : ST_ANNOUNCE_OFF);
        broadcast(mgr + (joined ? ON_CONNECT_LIST : ON_DISCONNECT_LIST), (uint32_t)slot + 1);
    }
    pthread_mutex_unlock(&frame_lock);
}

// [9] the device ids, in memory from the game's allocator (the game frees it).
static id_vector_t list_ids(void *mgr) {
    (void)mgr;
    STAT(ST_MGR_DEVICES);
    id_vector_t out = {0};
    const unsigned mask = atomic_load(&told) & pads_live_mask();
    const int count = __builtin_popcount(mask);
    if (count == 0) return out;
    ONCE(said_listed, "game: asked for the controller list: %d controller%s", count, count == 1 ? "" : "s");
    uint32_t *ids = game_alloc(108, sizeof(uint32_t) * (uint64_t)count, 16, 0, 1);
    if (!ids) return out;
    int k = 0;
    for (unsigned rest = mask; rest; rest &= rest - 1) ids[k++] = (uint32_t)__builtin_ctz(rest) + 1;
    out.first = ids;
    out.last = out.capacity = ids + count;
    return out;
}

// [10] is this id connected?
static bool has_id(void *mgr, const uint32_t *id) {
    (void)mgr;
    STAT(ST_MGR_CONNECTED);
    const bool yes = known_to_game(id);
    if (yes) { STAT(ST_MGR_CONNECTED_YES); ONCE(said_connected[*id], "game: asked whether controller %u is connected: yes", *id); }
    return yes;
}

// [11] which button icons to show.
static info_t describe(void *mgr, const uint32_t *id) {
    (void)mgr;
    STAT(ST_MGR_CAPS);
    info_t r = {0};
    if (known_to_game(id)) r.icons = pads_type(*id);
    r.ok = r.icons != 0;
    return r;
}

// [12] the controller's current state.
static sample_t sample(void *mgr, const uint32_t *id) {
    (void)mgr;
    STAT(ST_MGR_STATE);
    sample_t r = {0};
    r.ok = known_to_game(id) && pads_state(*id, r.bytes);
    if (r.ok && (r.bytes[0] || r.bytes[1])) {
        STAT(ST_MGR_STATE_INPUT);
        ONCE(said_input[*id], "game: read a button press from controller %u (buttons 0x%02x%02x)", *id, r.bytes[1], r.bytes[0]);
    }
    return r;
}

// [13] light bar: color is 0xBBGGRR with bit 24 set, or 0 when the controller leaves its player.
static bool light(void *mgr, const uint32_t *id, uint32_t color) {
    (void)mgr;
    STAT(ST_MGR_LIGHT);
    if (id && *id <= PAD_MAX) ONCE(said_light[*id], "game: set controller %u's player light (0x%08x): the controller has a player", *id, color);
    if (!(color >> 24 & 1) || !known_to_game(id) || !pads_has_light(*id)) return false;
    const float k = 1.0f / 255.0f;
    pads_set_light(*id, (float)(color & 0xFF) * k, (float)(color >> 8 & 0xFF) * k, (float)(color >> 16 & 0xFF) * k);
    return true;
}

static void nothing(void *mgr) { (void)mgr; }

bool backend_install(uint64_t vtable, const uint64_t expected[BACKEND_SLOTS], uint64_t alloc) {
    uint64_t *slot3 = (uint64_t *)vtable + 3;
    for (int i = 0; i < BACKEND_SLOTS; i++) {
        if (slot3[i] == expected[i]) continue;
        pg_log("manager slot %d holds an unexpected function: not installing", 3 + i);
        return false;
    }
    game_alloc = (game_alloc_t)alloc;
    const uint64_t table[BACKEND_SLOTS] = {
        [0] = (uint64_t)nothing,  [1] = (uint64_t)nothing,  [2] = (uint64_t)nothing, [3] = (uint64_t)nothing,  // 3..6
        [4] = (uint64_t)on_update,                                                                              // 7
        [5] = (uint64_t)nothing,                                                                                // 8
        [6] = (uint64_t)list_ids, [7] = (uint64_t)has_id, [8] = (uint64_t)describe,                             // 9..11
        [9] = (uint64_t)sample,   [10] = (uint64_t)light,                                                       // 12, 13
    };
    if (!patch_words(slot3, table, BACKEND_SLOTS)) { pg_log("manager vtable: mprotect failed"); return false; }
    return true;
}
