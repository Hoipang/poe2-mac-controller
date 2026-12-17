// Counters for the log's status lines: evidence that each hook is reached in the real game, with or without a
// controller. Relaxed atomics; read on the main thread.
#pragma once
#include <stdatomic.h>
#include <stdint.h>

enum {
    ST_MGR_UPDATE, ST_MGR_DEVICES, ST_MGR_CONNECTED, ST_MGR_CAPS, ST_MGR_STATE, ST_MGR_LIGHT,
    ST_MGR_STATE_INPUT, ST_MGR_CONNECTED_YES,  // states handed to the game with a button held; "connected?" answered yes
    ST_ANNOUNCE_ON, ST_ANNOUNCE_OFF,
    ST_HAPTIC_PLAY, ST_HAPTIC_UPDATE, ST_HAPTIC_STOP, ST_HAPTIC_STOP_ALL, ST_HAPTIC_DEVICE_FREED, ST_RUMBLE_OUT,
    ST_OPT_WASD, ST_OPT_ADDED,
    ST_POLL_N, ST_POLL_NS, ST_POLL_MAX_NS,  // per-frame controller read (Steam Input + rumble step), in the game's thread
    ST_COUNT
};
extern _Atomic uint64_t pg_stat[ST_COUNT];
#define STAT(k) atomic_fetch_add_explicit(&pg_stat[k], 1, memory_order_relaxed)
static inline void stat_time(uint64_t ns) {
    atomic_fetch_add_explicit(&pg_stat[ST_POLL_N], 1, memory_order_relaxed);
    atomic_fetch_add_explicit(&pg_stat[ST_POLL_NS], ns, memory_order_relaxed);
    uint64_t m = atomic_load_explicit(&pg_stat[ST_POLL_MAX_NS], memory_order_relaxed);
    while (ns > m && !atomic_compare_exchange_weak_explicit(&pg_stat[ST_POLL_MAX_NS], &m, ns, memory_order_relaxed, memory_order_relaxed)) {}
}
static inline uint64_t stat_get(int k) { return atomic_load_explicit(&pg_stat[k], memory_order_relaxed); }
