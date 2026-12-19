// Steam Input: see steam_input.h. Uses Steam's flat C API, looked up in the process (the game loads libsteam_api).
#include "steam_input.h"

#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include <libgen.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <math.h>

#include "log.h"

// From Valve's isteaminput.h (SDK, SteamInput007): these two are declared under #pragma pack(push, 1).
#pragma pack(push, 1)
typedef struct { int mode; float x, y; bool active; } analog_t;
typedef struct { bool state, active; } digital_t;
#pragma pack(pop)

#define ALL_CONTROLLERS UINT64_MAX
enum { T_STEAM_CONTROLLER = 1, T_XBOX360, T_XBOXONE, T_GENERIC, T_PS4, T_MFI, T_ANDROID, T_JOYCON_PAIR, T_JOYCON,
       T_SWITCH_PRO, T_MOBILE, T_PS3, T_PS5, T_STEAM_DECK, T_STEAMOS_HANDHELD, T_SWITCH2_PRO, T_STEAM_CONTROLLER_2026 };

static struct {
    void *(*iface)(void);
    bool (*init)(void *, bool);
    bool (*manifest)(void *, const char *);
    void (*run_frame)(void *, bool);
    int (*connected)(void *, uint64_t *);
    uint64_t (*set_handle)(void *, const char *);
    void (*activate)(void *, uint64_t, uint64_t);
    uint64_t (*digital_handle)(void *, const char *);
    digital_t (*digital)(void *, uint64_t, uint64_t);
    uint64_t (*analog_handle)(void *, const char *);
    analog_t (*analog)(void *, uint64_t, uint64_t);
    int (*type)(void *, uint64_t);
    void (*led)(void *, uint64_t, uint8_t, uint8_t, uint8_t, unsigned);
    void (*vibrate)(void *, uint64_t, unsigned short, unsigned short);
    int (*digital_origins)(void *, uint64_t, uint64_t, uint64_t, int *);  // optional: diagnostics only
    int (*analog_origins)(void *, uint64_t, uint64_t, uint64_t, int *);
    const char *(*origin_name)(void *, int);
    uint64_t (*current_set)(void *, uint64_t);
    bool (*binding_revision)(void *, uint64_t, int *, int *);
} api;

static void *si;          // ISteamInput*
static _Atomic int status; // 0 not tried, 2 starting (in the background), 1 ready, -1 given up
static double next_try;   // when to try again while Steam isn't up yet
static uint64_t set;      // action set handle
static double next_resolve;

// Engine buttons (pads.h): byte, bit.
static const struct { const char *name; uint8_t byte, bit; } BUTTONS[] = {
    {"dpad_up", 0, 0x01}, {"dpad_down", 0, 0x02}, {"dpad_left", 0, 0x04}, {"dpad_right", 0, 0x08},
    {"start", 0, 0x10},   {"back", 0, 0x20},      {"l3", 0, 0x40},        {"r3", 0, 0x80},
    {"lb", 1, 0x01},      {"rb", 1, 0x02},        {"a", 1, 0x04},         {"b", 1, 0x08},
    {"x", 1, 0x10},       {"y", 1, 0x20},         {"lt_click", 1, 0x40},  {"rt_click", 1, 0x80},
};
#define NBUTTONS (sizeof BUTTONS / sizeof BUTTONS[0])
static const char *ANALOGS[] = {"left_stick", "right_stick", "left_trigger", "right_trigger"};
static uint64_t button_h[NBUTTONS], analog_h[4];

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + t.tv_nsec / 1e9;
}

static bool resolve_api(void) {
#define SYM(field, name) if (!(*(void **)&api.field = dlsym(RTLD_DEFAULT, name))) { pg_log("steam input: %s not found", name); return false; }
    SYM(iface, "SteamAPI_SteamInput_v007");
    SYM(init, "SteamAPI_ISteamInput_Init");
    SYM(manifest, "SteamAPI_ISteamInput_SetInputActionManifestFilePath");
    SYM(run_frame, "SteamAPI_ISteamInput_RunFrame");
    SYM(connected, "SteamAPI_ISteamInput_GetConnectedControllers");
    SYM(set_handle, "SteamAPI_ISteamInput_GetActionSetHandle");
    SYM(activate, "SteamAPI_ISteamInput_ActivateActionSet");
    SYM(digital_handle, "SteamAPI_ISteamInput_GetDigitalActionHandle");
    SYM(digital, "SteamAPI_ISteamInput_GetDigitalActionData");
    SYM(analog_handle, "SteamAPI_ISteamInput_GetAnalogActionHandle");
    SYM(analog, "SteamAPI_ISteamInput_GetAnalogActionData");
    SYM(type, "SteamAPI_ISteamInput_GetInputTypeForHandle");
    SYM(led, "SteamAPI_ISteamInput_SetLEDColor");
    SYM(vibrate, "SteamAPI_ISteamInput_TriggerVibration");
#undef SYM
    *(void **)&api.digital_origins = dlsym(RTLD_DEFAULT, "SteamAPI_ISteamInput_GetDigitalActionOrigins");
    *(void **)&api.analog_origins = dlsym(RTLD_DEFAULT, "SteamAPI_ISteamInput_GetAnalogActionOrigins");
    *(void **)&api.origin_name = dlsym(RTLD_DEFAULT, "SteamAPI_ISteamInput_GetStringForActionOrigin");
    *(void **)&api.current_set = dlsym(RTLD_DEFAULT, "SteamAPI_ISteamInput_GetCurrentActionSet");
    *(void **)&api.binding_revision = dlsym(RTLD_DEFAULT, "SteamAPI_ISteamInput_GetControllerBindingRevision");
    return true;
}

static bool manifest_path(char out[PATH_MAX]) {
    const char *env = getenv("POE2_CONTROLLER_STEAM_MANIFEST");
    if (env && *env) { strlcpy(out, env, PATH_MAX); return true; }
    Dl_info info;
    if (!dladdr((const void *)&si_poll, &info) || !info.dli_fname) return false;
    char lib[PATH_MAX];
    strlcpy(lib, info.dli_fname, sizeof lib);
    snprintf(out, PATH_MAX, "%s/steam_input/manifest.vdf", dirname(lib));
    return true;
}

// Logs a Steam call that held the game's thread for long (a frame is ~12 ms).
static void slow(const char *what, double since) {
    double ms = (now() - since) * 1000;
    if (ms > 30) pg_log("steam input: %s took %.0f ms on the game's thread", what, ms);
}

// Steam is initialised by the game a little after the library loads: try until the interface exists. Init and the
// action manifest (Steam reads and applies the layouts) run on a background queue, as they can take long; no other
// Steam Input call is made until they finish.
static bool ready(void) {
    int st = atomic_load(&status);
    if (st) return st == 1;
    double t = now();
    if (t < next_try) return false;
    next_try = t + 0.5;
    static bool have_api;
    if (!have_api && !(have_api = resolve_api())) { atomic_store(&status, -1); return false; }
    if (!(si = api.iface())) return false;  // not yet
    static char path[PATH_MAX];
    if (!manifest_path(path)) { pg_log("steam input: can't locate the library's folder"); atomic_store(&status, -1); return false; }
    atomic_store(&status, 2);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        double t0 = now();
        api.init(si, true);  // we call RunFrame ourselves, once per game frame
        double t1 = now();
        bool ok = api.manifest(si, path);
        double t2 = now();
        if (!ok) {
            pg_log("steam input: Steam refused the action manifest %s", path);
            atomic_store(&status, -1);
            return;
        }
        pg_log("steam input: ready, action manifest %s (Init %.0f ms, manifest %.0f ms, in the background)", path,
               (t1 - t0) * 1000, (t2 - t1) * 1000);
        atomic_store(&status, 1);
    });
    return false;
}

// Action handles are 0 until Steam has loaded the configuration: resolve again once a second until they all exist.
static bool resolved(void) {
    if (set && analog_h[3] && button_h[NBUTTONS - 1]) return true;
    double t = now();
    if (t < next_resolve) return false;
    next_resolve = t + 1.0;
    set = api.set_handle(si, "Gamepad");
    int missing = 0;
    for (unsigned i = 0; i < NBUTTONS; i++) missing += !(button_h[i] = api.digital_handle(si, BUTTONS[i].name));
    for (int i = 0; i < 4; i++) missing += !(analog_h[i] = api.analog_handle(si, ANALOGS[i]));
    slow("resolving the actions", t);
    if (set && !missing) { pg_log("steam input: action set and %u actions resolved", (unsigned)NBUTTONS + 4); return true; }
    return false;
}

static float clamp1(float v) { return v > 1 ? 1 : v < -1 ? -1 : v; }

// Diagnostics, once per controller: does Steam's layout for it bind our actions, and does any input ever arrive?
// Steam applies the library's layout ("PoE2 Mac gamepad") only while the player hasn't picked another layout for the
// game; with another one, our actions are unbound and the game sees a controller that never presses anything.
#define LAYOUT_HINT "Check: in Steam, right-click Path of Exile 2 > Properties > Controller > Controller Configurator, which shows the layout in use; it should be \"PoE2 Mac gamepad\", this tool's default layout for the game. Then restart the game."
static struct { uint64_t handle; double since; bool checked, input, hinted, moved[4]; uint16_t prev; int logged; } seen[SI_MAX];
static _Atomic uint64_t presses;
uint64_t si_presses(void) { return presses; }
#define PRESS_LOG_MAX 40  // presses logged one by one per controller; after that they are only counted

static void origin_text(char *out, size_t size, int count, const int *origins) {
    out[0] = 0;
    for (int k = 0; k < count && k < 3; k++) {
        const char *n = api.origin_name ? api.origin_name(si, origins[k]) : NULL;
        char one[48];
        if (n && *n) snprintf(one, sizeof one, "%s%s", k ? "+" : "", n);
        else snprintf(one, sizeof one, "%s#%d", k ? "+" : "", origins[k]);
        strlcat(out, one, size);
    }
}

static void check_bindings(uint64_t h, int type) {
    const char *model = si_type_name(type);
    int major = -1, minor = -1;
    if (api.binding_revision && api.binding_revision(si, h, &major, &minor))
        pg_log("steam input: %s: Steam's layout revision %d.%d (this tool's layouts are revision 2)", model, major, minor);
    else if (api.binding_revision) pg_log("steam input: %s: Steam has no layout loaded for this controller yet", model);
    if (api.current_set) {
        uint64_t cur = api.current_set(si, h);
        pg_log("steam input: %s: active action set %s", model, cur == set ? "\"Gamepad\" (ours)" : cur ? "is another set" : "none");
    }
    if (!api.digital_origins || !api.analog_origins) return;
    int origins[8], bound = 0, total = (int)NBUTTONS + 4;
    char missing[256] = "", map[1400] = "", one[160], names[120];
    for (unsigned k = 0; k < NBUTTONS + 4; k++) {
        const bool digital = k < NBUTTONS;
        const char *name = digital ? BUTTONS[k].name : ANALOGS[k - NBUTTONS];
        int n = digital ? api.digital_origins(si, h, set, button_h[k], origins)
                        : api.analog_origins(si, h, set, analog_h[k - NBUTTONS], origins);
        if (n > 8) n = 8;
        if (n > 0) { bound++; origin_text(names, sizeof names, n, origins); snprintf(one, sizeof one, " %s=%s", name, names); }
        else { snprintf(one, sizeof one, " %s=-", name); strlcat(missing, " ", sizeof missing); strlcat(missing, name, sizeof missing); }
        strlcat(map, one, sizeof map);
    }
    pg_log("steam input: %s: bindings:%s", model, map);
    if (bound == total) pg_log("steam input: %s: Steam's layout binds all %d actions", model, total);
    else pg_log("steam input: %s: Steam's layout binds only %d of %d actions (unbound:%s). Steam is using another "
                "controller layout for this game. " LAYOUT_HINT, model, bound, total, missing);
}

static void diagnose(const si_pad_t *p) {
    int free_i = -1, i;
    for (i = 0; i < SI_MAX && seen[i].handle != p->handle; i++)
        if (free_i < 0 && !seen[i].handle) free_i = i;
    if (i == SI_MAX) {
        if (free_i < 0) return;
        i = free_i; seen[i].handle = p->handle; seen[i].since = now();
        seen[i].checked = seen[i].input = seen[i].hinted = false;
        memset(seen[i].moved, 0, sizeof seen[i].moved); seen[i].prev = 0; seen[i].logged = 0;
    }
    // Every new press (and each stick or trigger's first big move), so a log shows what Steam delivers.
    const uint16_t now_bits = (uint16_t)(p->state[0] | p->state[1] << 8), down = now_bits & ~seen[i].prev;
    seen[i].prev = now_bits;
    for (unsigned k = 0; k < NBUTTONS; k++) {
        if (!(down & (BUTTONS[k].bit << (8 * BUTTONS[k].byte)))) continue;
        atomic_fetch_add(&presses, 1);
        if (seen[i].logged < PRESS_LOG_MAX) {
            seen[i].logged++;
            pg_log("steam input: %s: %s pressed%s", si_type_name(p->steam_type), BUTTONS[k].name,
                   seen[i].logged == PRESS_LOG_MAX ? " (further presses are counted in the status lines)" : "");
        }
    }
    float a[6]; memcpy(a, p->state + 4, sizeof a);
    const float mag[4] = {fabsf(a[0]) > fabsf(a[1]) ? fabsf(a[0]) : fabsf(a[1]), fabsf(a[2]) > fabsf(a[3]) ? fabsf(a[2]) : fabsf(a[3]), a[4], a[5]};
    for (int k = 0; k < 4; k++)
        if (!seen[i].moved[k] && mag[k] > 0.5f) { seen[i].moved[k] = true; pg_log("steam input: %s: %s moved", si_type_name(p->steam_type), ANALOGS[k]); }
    if (!seen[i].checked) { seen[i].checked = true; check_bindings(p->handle, p->steam_type); }
    if (seen[i].input) return;
    float f[4]; memcpy(f, p->state + 4, sizeof f);
    bool any = p->state[0] || p->state[1];
    for (int k = 0; k < 4; k++) any |= f[k] > 0.5f || f[k] < -0.5f;
    if (any) { seen[i].input = true; pg_log("steam input: %s: first input received", si_type_name(p->steam_type)); return; }
    if (!seen[i].hinted && now() - seen[i].since > 45) {
        seen[i].hinted = true;
        pg_log("steam input: %s: no button or stick input from Steam in 45 s. If you pressed buttons, Steam is probably "
               "using another controller layout for this game. " LAYOUT_HINT, si_type_name(p->steam_type));
    }
}

int si_poll(si_pad_t *out, int max) {
    if (!ready()) return -1;
    double t = now();
    api.run_frame(si, true);
    uint64_t h[SI_MAX];
    int n = api.connected(si, h);
    slow("RunFrame", t);
    if (n < 0) n = 0;
    if (n > SI_MAX) n = SI_MAX;
    if (n > max) n = max;
    if (!n || !resolved()) {
        for (int i = 0; i < n; i++) { out[i] = (si_pad_t){.handle = h[i], .steam_type = api.type(si, h[i])}; }
        return n;
    }
    api.activate(si, ALL_CONTROLLERS, set);
    for (int i = 0; i < n; i++) {
        si_pad_t *p = &out[i];
        memset(p, 0, sizeof *p);
        p->handle = h[i];
        p->steam_type = api.type(si, h[i]);
        for (unsigned k = 0; k < NBUTTONS; k++)
            if (api.digital(si, h[i], button_h[k]).state) p->state[BUTTONS[k].byte] |= BUTTONS[k].bit;
        analog_t ls = api.analog(si, h[i], analog_h[0]), rs = api.analog(si, h[i], analog_h[1]);
        analog_t lt = api.analog(si, h[i], analog_h[2]), rt = api.analog(si, h[i], analog_h[3]);
        // A fully pulled trigger also counts if the analog binding is missing (lt_click/rt_click are full pulls).
        float ltv = lt.x > 0 ? clamp1(lt.x) : 0, rtv = rt.x > 0 ? clamp1(rt.x) : 0;
        if ((p->state[1] & 0x40) && ltv < 1) ltv = 1;
        if ((p->state[1] & 0x80) && rtv < 1) rtv = 1;
        if (ltv >= 30.0f / 255) p->state[1] |= 0x40;
        if (rtv >= 30.0f / 255) p->state[1] |= 0x80;
        float f[6] = {clamp1(ls.x), clamp1(ls.y), clamp1(rs.x), clamp1(rs.y), ltv, rtv};
        memcpy(p->state + 4, f, sizeof f);
        diagnose(p);
    }
    return n;
}

const char *si_type_name(int t) {
    switch (t) {
    case T_STEAM_CONTROLLER: return "Steam Controller";
    case T_XBOX360: return "Xbox 360";
    case T_XBOXONE: return "Xbox";
    case T_GENERIC: return "generic gamepad";
    case T_PS4: return "DualShock 4";
    case T_JOYCON_PAIR: return "Joy-Con pair";
    case T_JOYCON: return "Joy-Con";
    case T_SWITCH_PRO: return "Switch Pro Controller";
    case T_PS3: return "DualShock 3";
    case T_PS5: return "DualSense";
    case T_STEAM_DECK: return "Steam Deck";
    case T_STEAMOS_HANDHELD: return "SteamOS handheld";
    case T_SWITCH2_PRO: return "Switch 2 Pro Controller";
    case T_STEAM_CONTROLLER_2026: return "Steam Controller (2026)";
    default: return "controller";
    }
}
bool si_type_playstation(int t) { return t == T_PS4 || t == T_PS5 || t == T_PS3; }
bool si_type_has_light(int t) { return t == T_PS4 || t == T_PS5; }

void si_set_light(uint64_t handle, uint8_t r, uint8_t g, uint8_t b) {
    if (atomic_load(&status) == 1) api.led(si, handle, r, g, b, 0 /* k_ESteamInputLEDFlag_SetColor */);
}
void si_rumble(uint64_t handle, uint16_t left, uint16_t right) {
    if (atomic_load(&status) == 1) api.vibrate(si, handle, left, right);
}
