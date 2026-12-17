// Rumble (haptics.c), driven the way the game drives it. Each step reproduces a call sequence of the reference build:
//   creation     breakpoint at the player tick (0x10081f11c) with x0 = the players' input object
//   play         PlayHapticEvent (0x10081adec): device = haptics->devices[player]; intensity = setting% * 0.01 *
//                device->scale; device->vt[+0x20](device, &row_handle, &{intensity, 0, 0})
//   heartbeat    0x10082d41c: device->vt[+0x20](device, &haptics->rows[0], &{intensity}) - row read without a check
//   stop         0x1008208c4: device->vt[+0x30](device, haptics) - the haptics object is the heartbeat's row handle
//   stop all     0x10081c0c8: vt[+0x30], then vt[+0x38](1), vt[+0x38](0)
//   destruction  0x1008747a0: device->vt[+0x08] for +0x38 and +0x30, then operator delete on the haptics object
// The creation also runs once through a real hardware breakpoint, on a function that starts like the player tick.
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "haptics.h"
#include "hwbp.h"

static int fails;
#define CHECK(c, ...) do { bool ok_ = (c); printf("  %s ", ok_ ? "ok  " : "FAIL"); printf(__VA_ARGS__); printf("\n"); fails += !ok_; } while (0)

// ---------- Recorded output: the calls into the Windows Xbox device copy (xdev.h) ----------
typedef struct { char op; uint32_t pad; const uint8_t *row; float intensity, pan; int32_t category; } call_t;
static call_t calls[64];
static int ncalls;
void xd_play(uint32_t pad, const uint8_t *row, float intensity, float pan) { calls[ncalls++] = (call_t){'p', pad, row, intensity, pan, 0}; }
void xd_update(uint32_t pad, const uint8_t *row, float intensity, float pan) { calls[ncalls++] = (call_t){'u', pad, row, intensity, pan, 0}; }
void xd_stop(uint32_t pad, const uint8_t *row) { calls[ncalls++] = (call_t){'s', pad, row, 0, 0, 0}; }
void xd_stop_category(uint32_t pad, int32_t category) { calls[ncalls++] = (call_t){'c', pad, NULL, 0, 0, category}; }
static bool near(float a, float b) { return fabsf(a - b) < 1e-4f; }

// ---------- The game's side ----------
static int news;
static void *game_new(size_t n) { news++; return malloc(n); }
static uint8_t guard;
static uint64_t singleton[0x300 / 8];
static uint64_t assignment[2];  // {u32 id, u8 valid} per player

typedef struct { const uint8_t *row; void *ref; } row_handle_t;
typedef struct { float intensity, pan; uint64_t reserved; } params_t;
typedef void (*play_fn)(void *, const row_handle_t *, const params_t *);
typedef void (*update_fn)(void *, const row_handle_t *, float, float);
typedef void (*stop_fn)(void *, const void *);
typedef void (*stop_all_fn)(void *, int32_t);
typedef void (*delete_fn)(void *);
static uint64_t vt(void *dev, int off) { return (*(uint64_t **)dev)[off / 8]; }
static float scale(void *dev) { float f; memcpy(&f, (uint8_t *)dev + 8, 4); return f; }

static void make_row(uint8_t row[48], float strength, bool loop, int32_t cat, int32_t ms, float low, float high) {
    memset(row, 0, 48);
    memcpy(row + 0x14, &strength, 4);
    row[0x18] = loop;
    memcpy(row + 0x19, &cat, 4);
    memcpy(row + 0x1d, &ms, 4);
    memcpy(row + 0x21, &low, 4);
    memcpy(row + 0x25, &high, 4);
}

static void game_play(uint8_t *players, uint32_t player, const uint8_t *row, int setting) {
    uint8_t *h = *(uint8_t **)(players + 0x630);
    if (!h || player > 1) return;
    void *dev = ((void **)(h + 0x30))[player];
    if (!dev) return;
    row_handle_t rh = {row, NULL};
    params_t p = {setting * 0.01f * scale(dev), 0, 0};
    ((play_fn)vt(dev, 0x20))(dev, &rh, &p);
}

// ---------- A function that starts like the player tick, for the hardware breakpoint ----------
uint64_t tick_like(uint8_t *players);
__asm__(".text\n.p2align 2\n.globl _tick_like\n_tick_like:\n"
        "  sub sp, sp, #0x1a0\n"
        "  str x0, [sp, #0x190]\n"
        "  ldr x8, [sp, #0x190]\n"
        "  ldr x0, [x8, #0x630]\n"
        "  add sp, sp, #0x1a0\n"
        "  ret\n");
static void say(const char *fmt, ...) { (void)fmt; }
static void *on_thread(void *arg) { return (void *)tick_like(arg); }

int main(void) {
    printf("haptics\n");
    CHECK(!haptics_init(game_new, (uint64_t)&guard, (uint64_t)singleton, 0xA9BF7BFD), "init refuses a tick that does not start with sub sp");
    CHECK(haptics_init(game_new, (uint64_t)&guard, (uint64_t)singleton, 0xD10683FF), "init (sub sp, sp, #0x1a0)");
    singleton[0x280 / 8] = (uint64_t)assignment;
    guard = 1;
    assignment[0] = 0x100000002ULL;  // player 0: controller 2
    assignment[1] = 0;               // player 1: none

    // Creation, called directly
    uint8_t *players = calloc(1, 0x700);
    arm_thread_state64_t s;
    memset(&s, 0, sizeof s);
    s.__x[0] = (uint64_t)players;
    arm_thread_state64_set_sp(s, 0x16f000000ULL);
    arm_thread_state64_set_pc_fptr(s, (void *)0x10081f11cULL);
    gate_player_tick(&s);
    uint8_t *h = *(uint8_t **)(players + 0x630);
    CHECK(h && news == 1, "tick: haptics object created with the game's operator new");
    CHECK(arm_thread_state64_get_sp(s) == 0x16f000000ULL - 0x1a0 && arm_thread_state64_get_pc(s) == 0x10081f120ULL,
          "tick: performs sub sp, #0x1a0 and continues at +4");
    void *d0 = h ? ((void **)(h + 0x30))[0] : NULL, *d1 = h ? ((void **)(h + 0x30))[1] : NULL;
    CHECK(d0 && d1 && scale(d0) == 1.0f, "devices for players 0 and 1, scale 1");
    const uint8_t *hb = h ? *(const uint8_t **)h : NULL;
    const uint8_t *hm = h ? *(const uint8_t **)(h + 0x10) : NULL, *hbig = h ? *(const uint8_t **)(h + 0x20) : NULL;
    float m_low = 0, b_high = 0;
    if (hm) memcpy(&m_low, hm + 0x21, 4);
    if (hbig) memcpy(&b_high, hbig + 0x25, 4);
    CHECK(hb && hm && hbig && hb[0x18] == 1 && !hm[0x18] && near(m_low, 0.40f) && near(b_high, 0.66f),
          "cached rows as on Windows: heartbeat (loops), hit medium (0.40 / 0.01), hit big (0.54 / 0.66)");
    int32_t cat = -1;
    if (hb) memcpy(&cat, hb + 0x19, 4);
    CHECK(cat == 1, "heartbeat row category: combat (1), as in HapticEvents.dat");
    gate_player_tick(&s);
    CHECK(*(uint8_t **)(players + 0x630) == h && news == 1 && haptics_installs() == 1, "tick again: existing object kept");

    // Play: HapticsCombatHitBig. The device passes the row, the intensity and the direction on unchanged.
    uint8_t hit[48], charge[48];
    make_row(hit, 0.75f, false, 1, 120, 0.54f, 0.66f);
    make_row(charge, 1.0f, true, 1, 120, 0.54f, 0.07f);
    ncalls = 0;
    game_play(players, 0, hit, 100);
    CHECK(ncalls == 1 && calls[0].op == 'p' && calls[0].pad == 2 && calls[0].row == hit && near(calls[0].intensity, 1.0f),
          "play: player 0 -> controller 2, the row and intensity 1.0");
    ncalls = 0;
    game_play(players, 0, hit, 50);
    CHECK(ncalls == 1 && near(calls[0].intensity, 0.5f), "play at 50%% intensity setting: intensity 0.5");
    ncalls = 0;
    game_play(players, 1, hit, 100);
    CHECK(ncalls == 0, "play for player 1 (no controller assigned): nothing");
    guard = 0;
    game_play(players, 0, hit, 100);
    CHECK(ncalls == 0, "assignment singleton not constructed yet: nothing");
    guard = 1;

    // Heartbeat, then stopped the game's way
    ncalls = 0;
    params_t p = {1.0f, 0, 0};
    ((play_fn)vt(d0, 0x20))(d0, (const row_handle_t *)h, &p);
    CHECK(ncalls == 1 && calls[0].op == 'p' && calls[0].row == hb, "heartbeat: the cached heartbeat row");
    ncalls = 0;
    ((stop_fn)vt(d0, 0x30))(d0, h);
    CHECK(ncalls == 1 && calls[0].op == 's' && calls[0].pad == 2 && calls[0].row == hb, "stop(haptics object) stops the heartbeat");

    // A looping charge, updated by the 3D path with a direction, then the categories stopped
    ncalls = 0;
    game_play(players, 0, charge, 100);
    row_handle_t rc = {charge, NULL};
    ((update_fn)vt(d0, 0x28))(d0, &rc, 0.5f, 0.3f);
    CHECK(ncalls == 2 && calls[1].op == 'u' && calls[1].row == charge && near(calls[1].intensity, 0.5f) && near(calls[1].pan, 0.3f),
          "update: row, intensity 0.5 and direction 0.3 passed on");
    ncalls = 0;
    ((stop_all_fn)vt(d0, 0x38))(d0, 1);
    ((stop_all_fn)vt(d0, 0x38))(d0, 0);
    CHECK(ncalls == 2 && calls[0].op == 'c' && calls[0].category == 1 && calls[1].category == 0 && calls[0].pad == 2,
          "stop all (1), (0): category stops on controller 2, as the Windows device takes them");

    // Controller reassigned while a loop runs: the stop reaches both controllers
    game_play(players, 0, charge, 100);
    assignment[0] = 0x100000003ULL;
    ncalls = 0;
    ((stop_fn)vt(d0, 0x30))(d0, &rc);
    CHECK(ncalls == 2 && calls[0].pad == 3 && calls[1].pad == 2 && calls[0].row == charge, "stop after reassignment: new and previous controller");

    // Destruction as the game does it
    ncalls = 0;
    ((delete_fn)vt(d1, 0x08))(d1);
    ((delete_fn)vt(d0, 0x08))(d0);
    free(h);
    CHECK(ncalls >= 1 && calls[ncalls - 1].op == 's' && calls[ncalls - 1].row == NULL, "destruction: devices stop whatever plays");

    // Through a real hardware breakpoint, on another thread
    uint8_t *players2 = calloc(1, 0x700);
    uint64_t at[1] = {(uint64_t)tick_like};
    hwbp_handler fn[1] = {gate_player_tick};
    CHECK(hwbp_install(at, fn, 1, say), "hardware breakpoint at a function starting with sub sp, sp, #0x1a0");
    pthread_t th;
    void *ret = NULL;
    pthread_create(&th, NULL, on_thread, players2);
    pthread_join(th, &ret);
    CHECK(ret && ret == *(void **)(players2 + 0x630) && hwbp_hits(0) == 1,
          "the function runs on with its frame intact and sees the haptics object created at its entry");
    ret = (void *)tick_like(players2);
    CHECK(ret == *(void **)(players2 + 0x630) && news == 2 && hwbp_hits(0) == 2, "second call: same object");

    printf(fails ? "%d FAILED\n" : "all passed\n", fails);
    return fails != 0;
}
