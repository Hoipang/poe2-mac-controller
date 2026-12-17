// The controller manager backend against a stand-in manager: announcements to listener records, the device list,
// state, caps, light, and the dispatch frame the game's listeners rely on.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

#include "backend.h"
#include "pads.h"
#include "stats.h"

void pg_log(const char *fmt, ...) { (void)fmt; }
static int fails;
#define CHECK(c, msg) do { if (c) printf("  ok    %s\n", msg); else { printf("  FAIL  %s\n", msg); fails++; } } while (0)

// ---- fake pads.h ----
static unsigned live;
unsigned pads_live_mask(void) { return live; }
void pads_poll(void) {}
bool pads_state(uint32_t id, uint8_t out[28]) { memset(out, (int)id, 28); return live & (1u << (id - 1)); }
int pads_type(uint32_t id) { return id == 2 ? PAD_TYPE_PLAYSTATION : PAD_TYPE_XBOX; }
bool pads_has_light(uint32_t id) { return id == 2; }
static float light_rgb[3];
void pads_set_light(uint32_t id, float r, float g, float b) { (void)id; light_rgb[0] = r; light_rgb[1] = g; light_rgb[2] = b; }
uint64_t pads_steam_handle(uint32_t id) { return id; }
void pads_start(void) {}

// ---- fake listener records: {vtable, tag}, 16 bytes each ----
typedef struct { const uint64_t *vt; uint64_t tag; } record_t;
static uint32_t heard[8]; static int nheard;
static uint64_t *destroy_list;  // when set, the second listener destroys the list mid-dispatch, as the game may
static int64_t rec_size(void *r) { (void)r; return sizeof(record_t); }
static void rec_notify(void *r, uint32_t id) {
    record_t *rec = r;
    heard[nheard++] = id * 10 + (uint32_t)rec->tag;
    if (destroy_list && rec->tag == 2) ((uint64_t *)destroy_list[0])[1] = 0;  // the game nulls the frame's next record
}
static const uint64_t rec_vt[5] = {0, 0, (uint64_t)rec_size, 0, (uint64_t)rec_notify};

static uint64_t fake_alloc_calls;
static void *fake_alloc(int tag, uint64_t size, uint64_t align, int a4, int a5) { (void)tag; (void)align; (void)a4; (void)a5; fake_alloc_calls++; return malloc(size); }

typedef struct { uint32_t *first, *last, *cap; } vec_t;
typedef struct { uint8_t b[28]; uint8_t ok; } sample_t;
typedef struct { int32_t icons; uint8_t ok, u[3]; } info_t;

int main(void) {
    printf("test_backend\n");
    // A manager: connected list at +0x08, disconnected at +0x88; each list {head word, first record}.
    static uint8_t mgr[0x200];
    record_t *on = calloc(3, sizeof(record_t)), *off = calloc(2, sizeof(record_t));
    on[0] = (record_t){rec_vt, 1}; on[1] = (record_t){rec_vt, 2}; on[2] = (record_t){NULL, 0};
    off[0] = (record_t){rec_vt, 5}; off[1] = (record_t){NULL, 0};
    uint64_t *on_list = (uint64_t *)(mgr + 0x08), *off_list = (uint64_t *)(mgr + 0x88);
    on_list[0] = 0xAAAA; on_list[1] = (uint64_t)on;
    off_list[0] = 0xBBBB; off_list[1] = (uint64_t)off;

    // A vtable with 3..13 holding "stubs", on its own page.
    uint64_t *vt = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    uint64_t expected[BACKEND_SLOTS];
    for (int i = 0; i < BACKEND_SLOTS; i++) vt[3 + i] = expected[i] = 0x1000 + (uint64_t)i;
    mprotect(vt, 4096, PROT_READ);
    uint64_t wrong[BACKEND_SLOTS]; memcpy(wrong, expected, sizeof wrong); wrong[4] = 1;
    CHECK(!backend_install((uint64_t)vt, wrong, (uint64_t)fake_alloc) && vt[7] == 0x1004, "unexpected slot: nothing written");
    CHECK(backend_install((uint64_t)vt, expected, (uint64_t)fake_alloc), "installs over the expected slots");
    void (*update)(void *) = (void (*)(void *))vt[7];
    vec_t (*devices)(void *) = (vec_t (*)(void *))vt[9];
    bool (*connected)(void *, const uint32_t *) = (bool (*)(void *, const uint32_t *))vt[10];
    info_t (*caps)(void *, const uint32_t *) = (info_t (*)(void *, const uint32_t *))vt[11];
    sample_t (*state)(void *, const uint32_t *) = (sample_t (*)(void *, const uint32_t *))vt[12];
    bool (*light)(void *, const uint32_t *, uint32_t) = (bool (*)(void *, const uint32_t *, uint32_t))vt[13];

    uint32_t id1 = 1, id2 = 2;
    live = 0b11;
    CHECK(!connected(mgr, &id1), "a live controller is unknown to the game until announced");
    update(mgr);
    CHECK(nheard == 2 && heard[0] == 11 && heard[1] == 12, "first update announces id 1 to every connected listener");
    CHECK(on_list[0] == 0xAAAA, "the list's head word is restored after the dispatch");
    update(mgr);
    CHECK(nheard == 4 && heard[2] == 21 && heard[3] == 22, "one announcement per update: id 2 next");
    vec_t v = devices(mgr);
    CHECK(v.last - v.first == 2 && v.first[0] == 1 && v.first[1] == 2 && v.cap == v.last && fake_alloc_calls == 1, "device list from the game's allocator");
    free(v.first);
    sample_t s = state(mgr, &id2);
    CHECK(s.ok == 1 && s.b[0] == 2 && s.b[27] == 2, "state: the controller's 28 bytes plus the valid flag");
    info_t c = caps(mgr, &id2);
    CHECK(c.ok && c.icons == PAD_TYPE_PLAYSTATION, "caps: PlayStation icons for id 2");
    CHECK(light(mgr, &id2, 0x1000000 | 0x0000FF) && light_rgb[0] == 1.0f && light_rgb[2] == 0.0f, "light bar: 0xBBGGRR with bit 24");
    CHECK(!light(mgr, &id2, 0) && !light(mgr, &id1, 0x10000FF), "light bar: off and no-light controllers refused");

    live = 0b10;
    update(mgr);
    CHECK(nheard == 5 && heard[4] == 15 && off_list[0] == 0xBBBB, "a departure is announced to the disconnected listeners");
    CHECK(!connected(mgr, &id1) && connected(mgr, &id2), "the departed id is gone, the other stays");
    sample_t gone = state(mgr, &id1);
    CHECK(!gone.ok, "no state for a departed id");

    live = 0b11; nheard = 0; destroy_list = on_list;
    update(mgr);
    CHECK(nheard == 2 && on_list[0] != 0xAAAA, "a list destroyed mid-dispatch: the dispatch stops without restoring");
    printf(fails ? "FAILED: %d\n" : "all passed\n", fails);
    return fails != 0;
}
