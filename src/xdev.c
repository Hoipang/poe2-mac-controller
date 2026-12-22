// The Windows Xbox haptics device: see xdev.h.
#include "xdev.h"

#include <dirent.h>
#include <dispatch/dispatch.h>
#include <limits.h>
#include <math.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "bundles.h"
#include "log.h"
#include "pads.h"
#include "steam_input.h"

enum { ROW_ID = 0x00, ROW_CLIP = 0x08, ROW_PRIORITY = 0x10, ROW_STRENGTH = 0x14, ROW_LOOP = 0x18, ROW_CATEGORY = 0x19,
       ROW_HZ = 0x1d, ROW_SMOOTH = 0x21, ROW_GATE = 0x25 };

static float clampf(float v, float lo, float hi) { return v < lo ? lo : v > hi ? hi : v; }
static int32_t rd_i32(const uint8_t *p) { int32_t v; memcpy(&v, p, 4); return v; }
static float rd_f32(const uint8_t *p) { float v; memcpy(&v, p, 4); return v; }
static const void *rd_ptr(const uint8_t *p) { const void *v; memcpy(&v, p, 8); return v; }

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + t.tv_nsec / 1e9;
}

// The game's strings are wchar_t (UTF-32 on macOS); ASCII only is needed here (ids and clip paths).
static void row_str(const uint8_t *row, int off, char *out, size_t cap) {
    const uint32_t *w = rd_ptr(row + off);
    size_t i = 0;
    for (; w && w[i] && i + 1 < cap; i++) out[i] = w[i] < 128 ? (char)w[i] : '?';
    out[i] = 0;
}

// ---------- Envelope (Windows: the function after the clip loader; constants copied) ----------
int xd_envelope(const int16_t *x, int n, int sample_rate, int out_hz, float smooth, float gate, uint16_t *left, uint16_t *right, int max) {
    long step = lroundf((float)sample_rate / (float)out_hz);
    if (step < 1 || n < 1) return 0;
    const float k = 3.0517578125e-05f;  // 1/32768
    float s = 0;
    int frames = 0;
    for (long start = 0; start < n && frames < max; start += step) {
        float calm = 0, sharp = 0;
        for (long i = 0; i < step && start + i < n; i++) {
            if (!i) continue;  // the first sample of a frame has no neighbour in it
            float v = fabsf((float)x[start + i]) * k, p = fabsf((float)x[start + i - 1]) * k;
            if (fabsf(v - p) > 0.1f) sharp = fmaxf(v, sharp);
            else calm = fmaxf(v, calm);
        }
        float a = fminf(fmaxf((fabsf(calm - s) * 2 + 1) * smooth, smooth), 0.99f);
        float l = (1 - a) * s + a * calm;
        float b = fminf(fmaxf((fabsf(sharp - l) * 2 + 1) * smooth, smooth), 0.99f);
        s = (1 - b) * l + b * sharp;
        left[frames] = (uint16_t)(int)fminf(l >= gate ? l * 65535 : 0, 65535);
        right[frames] = (uint16_t)(int)fminf(s >= gate ? s * 65535 : 0, 65535);
        frames++;
    }
    return frames;
}

// ---------- Clips ----------
typedef struct { char path[96]; int16_t *x; int n, rate; } clip_t;
static clip_t *clips;
static _Atomic int nclips;  // published after the background load

unsigned xd_clips(void) { return (unsigned)atomic_load(&nclips); }

// A clip from WAV bytes: mono 16-bit as is, or the 4th channel of a 16-bit clip with 4 or more channels (the channel
// the Windows client turns into rumble). Other formats play nothing, as on Windows.
static bool wav_clip(const uint8_t *d, size_t size, clip_t *c) {
    if (size < 44 || memcmp(d, "RIFF", 4) || memcmp(d + 8, "WAVE", 4)) return false;
    int ch = 0, bits = 0, rate = 0;
    for (size_t o = 12; o + 8 <= size;) {
        uint32_t len;
        memcpy(&len, d + o + 4, 4);
        if (!memcmp(d + o, "fmt ", 4) && len >= 16 && o + 24 <= size) {
            uint16_t c16, b16;
            memcpy(&c16, d + o + 10, 2); memcpy(&rate, d + o + 12, 4); memcpy(&b16, d + o + 22, 2);
            ch = c16; bits = b16;
        } else if (!memcmp(d + o, "data", 4) && (ch == 1 || ch >= 4) && bits == 16 && rate > 0) {
            size_t avail = size - (o + 8) < len ? size - (o + 8) : len, frame = (size_t)ch * 2;
            c->n = (int)(avail / frame);
            c->x = malloc((size_t)c->n * 2 + 2);
            if (!c->x) return false;
            const uint8_t *src = d + o + 8 + (ch == 1 ? 0 : 6);
            for (int i = 0; i < c->n; i++) memcpy(&c->x[i], src + (size_t)i * frame, 2);
            c->rate = rate;
            return true;
        }
        if (len > size - o - 8) break;
        o += 8 + len + (len & 1);
    }
    return false;
}

static bool load_wav(const char *file, clip_t *c) {
    FILE *f = fopen(file, "rb");
    if (!f) return false;
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *d = size > 44 && size < (64 << 20) ? malloc((size_t)size) : NULL;
    bool ok = d && fread(d, 1, (size_t)size, f) == (size_t)size && wav_clip(d, (size_t)size, c);
    fclose(f);
    free(d);
    return ok;
}

// Clips from a folder of WAVs (<folder>/<clip path>): POE2_CONTROLLER_HAPTICS_DIR, for tests and experiments.
static void scan(const char *root, const char *rel, clip_t *out, int *n, int cap) {
    char dir[PATH_MAX];
    snprintf(dir, sizeof dir, "%s/%s", root, rel);
    DIR *dp = opendir(dir);
    if (!dp) return;
    struct dirent *e;
    while ((e = readdir(dp)) && *n < cap) {
        if (e->d_name[0] == '.') continue;
        char r[PATH_MAX], full[PATH_MAX];
        snprintf(r, sizeof r, "%s%s%s", rel, *rel ? "/" : "", e->d_name);
        snprintf(full, sizeof full, "%s/%s", root, r);
        if (e->d_type == DT_DIR) { scan(root, r, out, n, cap); continue; }
        size_t len = strlen(r);
        if (len < 5 || strcasecmp(r + len - 4, ".wav") || len >= sizeof out->path) continue;
        clip_t c = {0};
        strlcpy(c.path, r, sizeof c.path);
        if (load_wav(full, &c)) out[(*n)++] = c;
    }
    closedir(dp);
}

// The clip path of each HapticEvents row (its second column), from the table file. Rows are fixed-size; strings are
// offsets into the variable data after the 8-byte 0xbb marker, UTF-16 ending in 4 zero bytes.
static int event_clips(const uint8_t *d, size_t size, char (*out)[96], int cap) {
    static const uint8_t marker[8] = {0xbb, 0xbb, 0xbb, 0xbb, 0xbb, 0xbb, 0xbb, 0xbb};
    if (size < 4) return 0;
    uint32_t rows;
    memcpy(&rows, d, 4);
    const uint8_t *m = memmem(d, size, marker, sizeof marker);
    if (!rows || !m || (size_t)(m - d) < 4 || ((size_t)(m - d) - 4) % rows) return 0;
    size_t row = ((size_t)(m - d) - 4) / rows, var = (size_t)(m - d), n = 0;
    if (row < 16) return 0;
    for (uint32_t i = 0; i < rows && (int)n < cap; i++) {
        uint64_t at;
        memcpy(&at, d + 4 + i * row + 8, 8);
        char path[96];
        size_t k = 0;
        for (size_t e = var + at; e + 4 <= size && memcmp(d + e, "\0\0\0\0", 4) && k + 1 < sizeof path; e += 2) {
            uint16_t ch;
            memcpy(&ch, d + e, 2);
            path[k++] = ch < 128 ? (char)ch : '?';
        }
        path[k] = 0;
        bool dup = !k;
        for (size_t j = 0; j < n && !dup; j++) dup = !strcasecmp(out[j], path);
        if (!dup) strlcpy(out[n++], path, sizeof out[0]);
    }
    return (int)n;
}

static void publish(clip_t *all, int n, const char *from, double t) {
    clips = all;
    atomic_store(&nclips, n);
    if (n) pg_log("rumble: %d haptic clips loaded from %s (%.0f ms)", n, from, (now() - t) * 1000);
    else pg_log("rumble: no haptic clips from %s: effects won't vibrate", from);
}

void xd_start(void) {  // tests: clips from POE2_CONTROLLER_HAPTICS_DIR
    static atomic_flag once;
    const char *dir = getenv("POE2_CONTROLLER_HAPTICS_DIR");
    if (!dir || !*dir || atomic_flag_test_and_set(&once)) return;
    char *root = strdup(dir);
    if (!root) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        int cap = 512, n = 0;
        clip_t *all = calloc((size_t)cap, sizeof *all);
        if (!all) { free(root); return; }
        double t = now();
        scan(root, "", all, &n, cap);
        publish(all, n, root, t);
        free(root);
    });
}

void xd_start_game(const char *game_dir, gb_decompress_fn decompress, gb_memsize_fn memsize) {
    static atomic_flag once;
    if (getenv("POE2_CONTROLLER_HAPTICS_DIR")) { xd_start(); return; }
    if (atomic_flag_test_and_set(&once)) return;
    char *dir = strdup(game_dir);
    if (!dir) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        double t = now();
        char why[256] = "";
        gb_t *g = gb_open(dir, decompress, memsize, why, sizeof why);
        free(dir);
        if (!g) { pg_log("rumble: can't read the game's data (%s): effects won't vibrate", why); return; }
        size_t size = 0;
        uint8_t *table = gb_read(g, "Data/Balance/HapticEvents.datc64", &size);
        enum { CAP = 512 };
        char (*paths)[96] = calloc(CAP, sizeof *paths);
        clip_t *all = calloc(CAP, sizeof *all);
        int npaths = table && paths ? event_clips(table, size, paths, CAP) : 0, n = 0, skipped = 0;
        free(table);
        for (int i = 0; i < npaths && all; i++) {
            size_t len = 0;
            uint8_t *wav = gb_read(g, paths[i], &len);
            clip_t c = {0};
            strlcpy(c.path, paths[i], sizeof c.path);
            if (wav && wav_clip(wav, len, &c)) all[n++] = c;
            else skipped++;
            free(wav);
        }
        pg_log("rumble: game data: %zu files indexed, %d haptic events' clips, %d skipped (other formats, as on Windows)",
               gb_files(g), npaths, skipped);
        gb_close(g);
        free(paths);
        if (all) publish(all, n, "the game's data", t);
    });
}

static const clip_t *find_clip(const char *path) {
    int n = atomic_load(&nclips);
    for (int i = 0; i < n; i++) if (!strcasecmp(clips[i].path, path)) return &clips[i];
    return NULL;
}

const int16_t *xd_clip(const char *path, int *n, int *rate) {
    const clip_t *c = find_clip(path);
    if (c && n) *n = c->n;
    if (c && rate) *rate = c->rate;
    return c ? c->x : NULL;
}

// ---------- Envelope cache (by row id, as on Windows) ----------
typedef struct { uint64_t key; int frames, hz; uint16_t *l, *r; } env_t;
static env_t cache[256];
static int ncache;
static os_unfair_lock cache_lock = OS_UNFAIR_LOCK_INIT;

static uint64_t fnv(const char *s) {
    uint64_t h = 0xcbf29ce484222325ull;
    while (*s) h = (h ^ (uint8_t)*s++) * 0x100000001b3ull;
    return h;
}

static const env_t *envelope(const uint8_t *row) {
    char id[128], path[128];
    row_str(row, ROW_ID, id, sizeof id);
    uint64_t key = fnv(id);
    os_unfair_lock_lock(&cache_lock);
    for (int i = 0; i < ncache; i++) if (cache[i].key == key) { os_unfair_lock_unlock(&cache_lock); return &cache[i]; }
    os_unfair_lock_unlock(&cache_lock);
    row_str(row, ROW_CLIP, path, sizeof path);
    const clip_t *c = find_clip(path);
    if (!c) return NULL;
    int hz = rd_i32(row + ROW_HZ);
    hz = hz < 10 ? 10 : hz > 120 ? 120 : hz;
    float smooth = clampf(rd_f32(row + ROW_SMOOTH), 0.01f, 1.0f), gate = clampf(rd_f32(row + ROW_GATE), 0.01f, 1.0f);
    long step = lroundf((float)c->rate / (float)hz);
    int max = (int)(c->n / (step > 0 ? step : 1)) + 2;
    uint16_t *l = malloc((size_t)max * 2), *r = malloc((size_t)max * 2);
    if (!l || !r) { free(l); free(r); return NULL; }
    int frames = xd_envelope(c->x, c->n, c->rate, hz, smooth, gate, l, r, max);
    os_unfair_lock_lock(&cache_lock);
    env_t *e = NULL;
    if (ncache < (int)(sizeof cache / sizeof cache[0])) {
        e = &cache[ncache];
        *e = (env_t){.key = key, .frames = frames, .hz = hz, .l = l, .r = r};
        ncache++;
    }
    os_unfair_lock_unlock(&cache_lock);
    if (!e) { free(l); free(r); return NULL; }
    pg_log("rumble: %s: %s, %d frames at %d Hz", id, path, frames, hz);
    return e;
}

// ---------- Devices (one per controller id) ----------
// Each controller keeps every effect the game has started and not stopped (a boss fight starts several rumble loops
// at once and stops them in any order); the motors play the strongest of them. A loop the game has neither restarted
// nor updated for LOOP_IDLE seconds is dropped, so a stop the game never sends cannot leave the controller rumbling.
enum { FX_MAX = 8 };
#define LOOP_IDLE 8.0
typedef struct {
    const uint8_t *row;
    const env_t *env;
    double start, touched;
    float level, left, right;
} fx_t;
typedef struct {
    fx_t fx[FX_MAX];
    int n;
    const uint8_t *cur;  // effect on the motors, NULL when idle
    long last;           // its last frame sent
} xdev_t;
static xdev_t dev[PAD_MAX];
static uint64_t sent_to[PAD_MAX];
static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;

static float finite_or(float v, float fallback) { return isfinite(v) ? v : fallback; }

static void scales(fx_t *f, float intensity, float pan) {
    float level = finite_or(intensity * rd_f32(f->row + ROW_STRENGTH), 0), p = clampf(finite_or(fabsf(pan), 0), 0, 1);
    f->level = level;
    f->left = clampf((1 + p) * level, 0, 1);
    f->right = clampf((1 - p) * level, 0, 1);
}
static fx_t *find(xdev_t *d, const uint8_t *row) {
    for (int i = 0; i < d->n; i++) if (d->fx[i].row == row) return &d->fx[i];
    return NULL;
}
static void drop(xdev_t *d, int i) { d->fx[i] = d->fx[--d->n]; }
// True if a outranks b: higher priority, then stronger.
static bool outranks(const fx_t *a, const fx_t *b) {
    const int32_t pa = rd_i32(a->row + ROW_PRIORITY), pb = rd_i32(b->row + ROW_PRIORITY);
    return pa != pb ? pa > pb : a->level > b->level;
}

void xd_play(uint32_t pad, const uint8_t *row, float intensity, float pan) {
    if (pad < 1 || pad > PAD_MAX || !row) return;
    const env_t *env = envelope(row);  // outside the device lock: may build the envelope
    os_unfair_lock_lock(&lock);
    xdev_t *d = &dev[pad - 1];
    const double t = now();
    fx_t *f = find(d, row);
    if (f) {  // the same effect again: restart it (its scales stay)
        f->start = f->touched = t;
        if (d->cur == row) d->last = -1;
    } else {
        if (d->n == FX_MAX) {  // full: the weakest goes
            int w = 0;
            for (int i = 1; i < d->n; i++) if (outranks(&d->fx[w], &d->fx[i])) w = i;
            if (d->cur == d->fx[w].row) d->cur = NULL;
            drop(d, w);
        }
        f = &d->fx[d->n++];
        *f = (fx_t){.row = row, .env = env, .start = t, .touched = t};
        scales(f, intensity, pan);
    }
    os_unfair_lock_unlock(&lock);
}

void xd_update(uint32_t pad, const uint8_t *row, float intensity, float pan) {
    if (pad < 1 || pad > PAD_MAX) return;
    os_unfair_lock_lock(&lock);
    fx_t *f = find(&dev[pad - 1], row);
    if (f) { scales(f, intensity, pan); f->touched = now(); }
    os_unfair_lock_unlock(&lock);
}

void xd_stop(uint32_t pad, const uint8_t *row) {
    if (pad < 1 || pad > PAD_MAX) return;
    os_unfair_lock_lock(&lock);
    xdev_t *d = &dev[pad - 1];
    for (int i = d->n - 1; i >= 0; i--) if (!row || d->fx[i].row == row) drop(d, i);
    os_unfair_lock_unlock(&lock);
}

void xd_stop_category(uint32_t pad, int32_t category) {
    if (pad < 1 || pad > PAD_MAX) return;
    os_unfair_lock_lock(&lock);
    xdev_t *d = &dev[pad - 1];
    for (int i = d->n - 1; i >= 0; i--) if (rd_i32(d->fx[i].row + ROW_CATEGORY) == category) drop(d, i);
    os_unfair_lock_unlock(&lock);
}

void xd_frame(void) {
    const double t = now();
    for (uint32_t id = 1; id <= PAD_MAX; id++) {
        uint64_t h = pads_steam_handle(id);
        uint16_t l = 0, r = 0;
        bool send = false;
        os_unfair_lock_lock(&lock);
        xdev_t *d = &dev[id - 1];
        fx_t *top = NULL;
        long top_idx = 0;
        for (int i = d->n - 1; i >= 0; i--) {  // finished, idle loops out; the strongest of the rest plays
            fx_t *f = &d->fx[i];
            long idx = f->env ? (long)((t - f->start) * f->env->hz) : 0;
            const bool loop = f->row[ROW_LOOP] && f->env && f->env->frames;
            if (loop && t - f->touched > LOOP_IDLE) { drop(d, i); continue; }
            if (!f->env || idx >= f->env->frames) {
                if (!loop) { drop(d, i); continue; }
                f->start += (double)(idx / f->env->frames) * f->env->frames / f->env->hz;
                idx %= f->env->frames;
            }
            if (!top || outranks(f, top)) { top = f; top_idx = idx; }
        }
        if (!top) {
            if (d->cur) { d->cur = NULL; send = true; }  // motors off
        } else {
            if (top->row != d->cur) { d->cur = top->row; d->last = -1; }
            if (top_idx != d->last) {
                l = (uint16_t)(int)(top->env->l[top_idx] * top->left);
                r = (uint16_t)(int)(top->env->r[top_idx] * top->right);
                d->last = top_idx;
                send = true;
            }
        }
        os_unfair_lock_unlock(&lock);
        if (h != sent_to[id - 1]) {  // another controller behind this id: the old one stops
            if (sent_to[id - 1]) si_rumble(sent_to[id - 1], 0, 0);
            sent_to[id - 1] = h;
        }
        if (send && h) si_rumble(h, l, r);
    }
}
