// poe2-mac-controller: native controller support for the Path of Exile 2 macOS client.
//
// The Mac client contains the complete controller code of the other platforms, with three gaps:
//   1. its controller manager is a stub that reports no devices       → backend.c fills in the manager's vtable
//   2. its input-mode parser reads the "gamepad" setting as mouse      → gates.c, hardware breakpoint
//   3. its input-mode support check accepts only mouse and WASD        → gates.c, hardware breakpoint
// With those closed, the game's own code does the rest: switching to the controller when one is used, assigning it
// to the player, building the controller UI, telling the server. No game code or file is modified (code pages cannot
// be written under the hardened runtime; the breakpoints are CPU registers and the vtable is data).
//
// Kill switch: set POE2_CONTROLLER_DISABLE=1 in the environment.
#import <AppKit/AppKit.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach-o/loader.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <sys/stat.h>
#include <time.h>

#import "backend.h"
#import "gates.h"
#import "haptics.h"
#import "hwbp.h"
#import "log.h"
#include "xdev.h"
#include "panel.h"
#import "options.h"
#import "triggers.h"
#import "stats.h"
#import "pads.h"
#import "resolver.h"
#import "diag.h"
#include "steam_input.h"

#define GAME_BUNDLE_ID "com.GGG.PathOfExile2"
#define VERSION "0.1.2"

// ---------- Log ----------
// Rumble clips: read from the game's own data with its own Oodle decompressor, in the background. The game folder is
// four levels above the executable (<game>/PathOfExileClient.app/Contents/MacOS/Path of Exile 2).
static void start_clips(const targets_t *t, uint64_t slide) {
    if (!t->fn[SIG_OODLE_DECOMPRESS] || !t->fn[SIG_OODLE_MEMSIZE]) {
        if (!getenv("POE2_CONTROLLER_HAPTICS_DIR")) { pg_log("rumble clips unavailable: the game's decompressor wasn't found"); return; }
    }
    char exe[PATH_MAX], real[PATH_MAX];
    uint32_t len = sizeof exe;
    if (_NSGetExecutablePath(exe, &len) || !realpath(exe, real)) { pg_log("rumble clips unavailable: no executable path"); return; }
    for (int up = 0; up < 4; up++) { char *slash = strrchr(real, '/'); if (!slash) return; *slash = 0; }
    xd_start_game(real, (gb_decompress_fn)(t->fn[SIG_OODLE_DECOMPRESS] + slide), (gb_memsize_fn)(t->fn[SIG_OODLE_MEMSIZE] + slide));
}

static char log_file[1024];
static pthread_mutex_t log_mu = PTHREAD_MUTEX_INITIALIZER;
void pg_log(const char *fmt, ...) {
    if (!log_file[0]) return;
    pthread_mutex_lock(&log_mu);
    FILE *f = fopen(log_file, "a");
    if (f) {
        time_t now = time(NULL);
        struct tm tm;
        char ts[32];
        strftime(ts, sizeof ts, "%Y-%m-%d %H:%M:%S", localtime_r(&now, &tm));
        fprintf(f, "%s  ", ts);
        va_list ap;
        va_start(ap, fmt);
        vfprintf(f, fmt, ap);
        va_end(ap);
        fputc('\n', f);
        fclose(f);
    }
    pthread_mutex_unlock(&log_mu);
}
static void log_open(void) {
    const char *home = getenv("HOME");
    if (!home) return;
    snprintf(log_file, sizeof log_file, "%s/Library/Logs/poe2-mac-controller.log", home);
    struct stat st;
    if (!stat(log_file, &st) && st.st_size > 512 * 1024) unlink(log_file);  // keep it small: start over
}
// The breakpoint engine reports through a printf-style callback.
static void hwbp_report(const char *fmt, ...) {
    char line[512];
    va_list args;
    va_start(args, fmt);
    vsnprintf(line, sizeof line, fmt, args);
    va_end(args);
    pg_log("%s", line);
}

// ---------- The running image ----------
static uint64_t mem_ptr(const void *img, const uint8_t *cell) {
    const image_t *im = img;
    uint64_t v = *(const uint64_t *)cell - (uint64_t)im->slide;
    return v >= im->text_vm && v < im->text_vm + im->text_size ? v : 0;
}
// The game executable's code section and data segments, through dyld's own section lookup.
static bool load_image(image_t *im) {
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const struct mach_header_64 *mh = (const struct mach_header_64 *)_dyld_get_image_header(i);
        if (mh->filetype != MH_EXECUTE) continue;
        memset(im, 0, sizeof *im);
        im->slide = _dyld_get_image_vmaddr_slide(i);
        im->ptr_at = mem_ptr;
        unsigned long size = 0;
        const uint8_t *text = getsectiondata(mh, "__TEXT", "__text", &size);
        if (text) {
            im->text = text;
            im->text_size = size;
            im->text_vm = (uint64_t)(uintptr_t)text - (uint64_t)im->slide;
        }
        static const char *const data_segments[] = {"__DATA_CONST", "__DATA"};
        for (int k = 0; k < 2; k++) {
            const uint8_t *seg = getsegmentdata(mh, data_segments[k], &size);
            if (!seg || im->ndata >= 4) continue;
            im->data[im->ndata++] = (typeof(im->data[0])){seg, (uint64_t)(uintptr_t)seg - (uint64_t)im->slide, size};
        }
        return im->text && im->ndata;
    }
    return false;
}

// ---------- Cursor ----------
// The other platforms hide the pointer in controller mode; the Mac build does not. Hidden while the game is in
// controller mode and in front. Moving the mouse makes the game switch back to mouse mode itself, which shows it again.
static const _Atomic uint8_t *mode_byte;
static void set_pointer_hidden(bool hidden) {
    static bool is_hidden;
    if (hidden == is_hidden) return;
    is_hidden = hidden;
    if (hidden) {
        CGDisplayHideCursor(kCGNullDirectDisplay);
        [NSCursor hide];
    } else {
        [NSCursor unhide];
        CGDisplayShowCursor(kCGNullDirectDisplay);
    }
}
static const char *mode_name(uint8_t m) {
    switch (m) { case 1: return "click to move"; case 2: return "controller"; case 4: return "WASD"; case 0xFF: return "not read yet"; default: return "?"; }
}

static void watch_mode(void) {  // main thread, every 0.1 s
    static uint8_t prev = 0xFF;
    const uint8_t mode = atomic_load(mode_byte);
    if (mode != prev) { pg_log("input mode: %u (%s) -> %u (%s)", prev, mode_name(prev), mode, mode_name(mode)); prev = mode; }
    set_pointer_hidden(mode == 2 && NSApp.isActive);
}

// Removes this library from DYLD_INSERT_LIBRARIES (colon-separated), leaving other entries such as the Steam
// overlay in place.
static void drop_self_from_env(void) {
    const char *v = getenv("DYLD_INSERT_LIBRARIES");
    Dl_info di;
    if (!v || !dladdr((const void *)drop_self_from_env, &di) || !di.dli_fname) return;
    const char *base = strrchr(di.dli_fname, '/');
    base = base ? base + 1 : di.dli_fname;
    char out[4096] = "", item[1024];
    for (const char *p = v; *p;) {
        size_t n = strcspn(p, ":");
        if (n < sizeof item) {
            memcpy(item, p, n);
            item[n] = 0;
            const char *ib = strrchr(item, '/');
            if (n && strcmp(ib ? ib + 1 : item, base)) {
                if (out[0]) strlcat(out, ":", sizeof out);
                strlcat(out, item, sizeof out);
            }
        }
        p += n + (p[n] == ':');
    }
    if (out[0]) setenv("DYLD_INSERT_LIBRARIES", out, 1);
    else unsetenv("DYLD_INSERT_LIBRARIES");
}

static bool in_game(void) {
    CFBundleRef b = CFBundleGetMainBundle();
    CFStringRef id = b ? CFBundleGetIdentifier(b) : NULL;
    return id && CFStringCompare(id, CFSTR(GAME_BUNDLE_ID), 0) == kCFCompareEqualTo;
}

static int bp_tick = -1, bp_trig = -1;  // breakpoint index of the rumble tick and the trigger probe
#define S(k) (unsigned long long)stat_get(k)
// One line of evidence per area. Breakpoint order: support gate, parser gate, then rumble and trigger probe if armed.
static void status(int seconds) {
    pg_log("status %ds: gates support %llu, parser %llu | manager update %llu, devices %llu, connected %llu, caps %llu, "
           "state %llu (with a button held %llu), light %llu, announced +%llu -%llu, controllers 0x%x | input mode %u | "
           "Steam presses %llu",
           seconds, hwbp_hits(0), hwbp_hits(1), S(ST_MGR_UPDATE), S(ST_MGR_DEVICES), S(ST_MGR_CONNECTED), S(ST_MGR_CAPS),
           S(ST_MGR_STATE), S(ST_MGR_STATE_INPUT), S(ST_MGR_LIGHT), S(ST_ANNOUNCE_ON), S(ST_ANNOUNCE_OFF), pads_live_mask(),
           mode_byte ? (unsigned)atomic_load(mode_byte) : 0u, (unsigned long long)si_presses());
    pg_log("status %ds: player tick %llu, haptics objects %u, play %llu, update %llu, stop %llu, stop-all %llu, devices freed %llu, "
           "rumble sent %llu | trigger probe %llu | input-method list: WASD seen %llu, Controller added %llu",
           seconds, bp_tick >= 0 ? hwbp_hits(bp_tick) : 0ULL, haptics_installs(), S(ST_HAPTIC_PLAY), S(ST_HAPTIC_UPDATE),
           S(ST_HAPTIC_STOP), S(ST_HAPTIC_STOP_ALL), S(ST_HAPTIC_DEVICE_FREED), S(ST_RUMBLE_OUT),
           bp_trig >= 0 ? hwbp_hits(bp_trig) : 0ULL, S(ST_OPT_WASD), S(ST_OPT_ADDED));
    pg_log("status %ds: area panels made %llu, leftover selection pointer cleared %llu", seconds,
           (unsigned long long)panel_made(), (unsigned long long)panel_cleared());
    uint64_t n = stat_get(ST_POLL_N);
    if (n) pg_log("status %ds: controller read per frame (Steam Input + rumble): avg %.1f us, max %.1f us over %llu frames",
                  seconds, stat_get(ST_POLL_NS) / 1000.0 / n, stat_get(ST_POLL_MAX_NS) / 1000.0, (unsigned long long)n);
}
#undef S

static void __attribute__((constructor)) boot(void) {
    if (!in_game()) return;
    // Loaded twice (for example, the launch option and a library of an older install): the first copy does the work.
    if (getenv("POE2_CONTROLLER_ACTIVE")) return;
    setenv("POE2_CONTROLLER_ACTIVE", "1", 1);
    drop_self_from_env();  // keep this library out of processes the game starts
    log_open();
    pg_log("poe2-mac-controller %s loaded", VERSION);
    diag_start();
    const char *off = getenv("POE2_CONTROLLER_DISABLE");
    if (off && *off && strcmp(off, "0")) { pg_log("disabled by POE2_CONTROLLER_DISABLE"); return; }

    image_t im;
    targets_t t;
    if (!load_image(&im)) { pg_log("could not read the game image: not installing"); return; }
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    bool ok = resolve_targets(&im, &t);
    pg_log("address search: %.0f ms", (CFAbsoluteTimeGetCurrent() - t0) * 1000);
    if (!ok) { pg_log("target not found: %s (different game build?): not installing, the game runs unchanged", t.error); return; }
    for (int s = 0; s < SIG_COUNT; s++)
        if (t.fn[s] != SIGS[s].ref) pg_log("%s at %#llx (reference build %#llx)", SIGS[s].name, t.fn[s], SIGS[s].ref);

    const uint64_t slide = (uint64_t)im.slide;
    uint64_t *slots = (uint64_t *)(t.mgr_vt + slide) + PADMGR_FIRST_SLOT;
    uint64_t expected[PADMGR_NSLOTS];
    memcpy(expected, slots, sizeof expected);  // verified by the resolver to be the Mac stubs

    // Gates first: without a backend they change nothing (no controller ever appears), whereas a backend without
    // gates would show the game a controller it refuses to switch to.
    gates_init(t.parser_ret + slide);
    uint64_t bp[HWBP_MAX] = {t.fn[SIG_SUPPORT] + slide, t.parser_bp + slide};
    hwbp_handler fn[HWBP_MAX] = {gate_support, gate_parser};
    int nbp = 2;
    // Rumble: a third breakpoint at the player tick creates the haptics object the Mac build never creates.
    void *(*game_new)(size_t) = (void *(*)(size_t))dlsym(RTLD_MAIN_ONLY, "_Znwm");  // the game's own operator new
    // Rumble is on unless POE2_CONTROLLER_RUMBLE=0; the trigger probe is opt-in. (The crashes on 2026-12-17 were the world
    // panel bug below, not rumble: same backtrace, opening the inventory.)
    const char *rv = getenv("POE2_CONTROLLER_RUMBLE"), *pv = getenv("POE2_CONTROLLER_TRIGGER_PROBE");
    bool want_rumble = !(rv && !strcmp(rv, "0")), want_probe = pv && *pv && strcmp(pv, "0");
    if (want_rumble) start_clips(&t, slide);
    if (!want_rumble) pg_log("rumble off (POE2_CONTROLLER_RUMBLE=0)");
    else if (!t.haptics) pg_log("rumble unavailable: %s (controllers work without it)", t.haptics_error);
    else if (!haptics_init(game_new, t.pad_guard + slide, t.pad_obj + slide, *(const uint32_t *)(t.player_tick + slide)))
        pg_log("rumble unavailable: game allocator or player tick not as expected");
    else { bp_tick = nbp; bp[nbp] = t.player_tick + slide; fn[nbp++] = gate_player_tick; }
    bool rumble = nbp == 3, probe = false;
    // Adaptive triggers (probe): a breakpoint on the call to the empty platform function records what the game asks.
    if (t.trigger_call && want_probe) {
        triggers_init(t.trigger_call + slide);
        bp_trig = nbp; bp[nbp] = t.trigger_call + slide; fn[nbp++] = gate_trigger; probe = true;
    }
    // area panel fix (a game bug controller mode reaches: opening the inventory crashed on a pointer the constructor
    // never sets). On by default; POE2_CONTROLLER_PANEL_FIX=0 turns it off.
    const char *fv = getenv("POE2_CONTROLLER_PANEL_FIX");
    bool panel = false;
    if (fv && !strcmp(fv, "0")) pg_log("area panel fix off (POE2_CONTROLLER_PANEL_FIX=0)");
    else if (!t.panel_bp) pg_log("area panel fix unavailable: %s", t.panel_error);
    else if (nbp >= HWBP_MAX) pg_log("area panel fix unavailable: no breakpoint left");
    else { bp[nbp] = t.panel_bp + slide; fn[nbp++] = gate_panel; panel = true; }
    if (!hwbp_install(bp, fn, nbp, hwbp_report)) { pg_log("hardware breakpoints unavailable: not installing"); return; }
    if (!backend_install(t.mgr_vt + slide, expected, t.fn[SIG_ALLOC] + slide)) return;
    mode_byte = (const _Atomic uint8_t *)(t.mode_byte + slide);
    bool item = false;
    if (!t.options) pg_log("\"Controller\" input method item unavailable: %s", t.options_error);
    else {
        uint64_t cells[8];
        for (int k = 0; k < t.ndropdown; k++) cells[k] = t.dropdown_slot[k] + slide;
        options_fns_t f = {t.list_append + slide, t.label_fn + slide, t.label_table + slide, t.icon_table + slide,
                           t.img_vt + slide, t.load_fn + slide, t.set_icon_fn + slide, t.release_fn + slide};
        item = options_install(&f, cells, t.ndropdown);
    }
    {   // Read back what was written: the manager vtable and the dropdown cells must now hold our functions.
        int mine = 0, cells_ok = 0;
        for (int k = 0; k < PADMGR_NSLOTS; k++) mine += slots[k] != expected[k];
        for (int k = 0; item && k < t.ndropdown; k++) cells_ok += *(const uint64_t *)(t.dropdown_slot[k] + slide) != t.list_append + slide;
        pg_log("check: manager vtable %d/%d entries replaced, dropdown %d/%d entries replaced, %d hardware breakpoints armed",
               mine, PADMGR_NSLOTS, cells_ok, item ? t.ndropdown : 0, nbp);
    }
    pg_log("installed: controller backend, 2 gates%s%s%s%s", rumble ? ", rumble" : "", item ? ", \"Controller\" input method item" : "",
           probe ? ", adaptive-trigger probe" : "", panel ? ", area panel fix" : "");

    dispatch_async(dispatch_get_main_queue(), ^{
        pads_start();
        __block int ticks = 0;
        [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
            (void)timer;
            watch_mode();
            ++ticks;
            // No periodic re-arming and no toggling of the rumble breakpoint here. Both walked every thread with
            // task_threads + thread_set_state, which stops each thread in turn. While an area loads the game runs
            // 1,500+ short-lived worker threads; stopping them mid-exit or inside the game's allocator deadlocked the
            // client (its watchdog then aborts). New threads already get the breakpoints from task_set_state in
            // hwbp_install, and the player tick handler does nothing once the haptics object exists, so the rumble
            // breakpoint simply stays armed (one exception per frame on the main thread, like the support gate).
            static unsigned logged_installs;
            if (haptics_installs() != logged_installs) { logged_installs = haptics_installs(); pg_log("rumble: haptics object created (%u)", logged_installs); }
            if (ticks == 100 || ticks == 300 || ticks % 600 == 0) status(ticks / 10);
            static int trig_logged;
            trigger_req_t req[8];
            for (int n = triggers_take(req, 8), k = 0; k < n; k++) {
                if (trig_logged >= 200) continue;  // enough to learn the format
                trig_logged++;
                char hex[3 * 32 + 1] = "";
                for (int b = 0; req[k].readable && b < 32; b++) snprintf(hex + 3 * b, 4, "%02x ", req[k].bytes[b]);
                pg_log("trigger request: pad %u, mode %u, intensity %u, arg %#llx%s%s", req[k].pad, req[k].mode, req[k].intensity,
                       (unsigned long long)req[k].arg, req[k].readable ? ", bytes " : "", hex);
            }
        }];
    });
}
