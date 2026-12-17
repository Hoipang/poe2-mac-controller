// Runs steam_input.c against a fake Steam Input (this file defines Steam's flat API functions, which the module finds
// with dlsym like it finds the real ones in the game).
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "../src/steam_input.h"

static int fails;
#define CHECK(c, ...) do { if (c) { printf("  ok   "); } else { printf("  FAIL "); fails++; } printf(__VA_ARGS__); printf("\n"); } while (0)

#include <stdarg.h>
static char logbuf[8192];
void pg_log(const char *fmt, ...) {
    char line[1024]; va_list ap; va_start(ap, fmt); vsnprintf(line, sizeof line, fmt, ap); va_end(ap);
    strlcat(logbuf, line, sizeof logbuf); strlcat(logbuf, "\n", sizeof logbuf);
}

#pragma pack(push, 1)
typedef struct { int mode; float x, y; bool active; } analog_t;
typedef struct { bool state, active; } digital_t;
#pragma pack(pop)

static char fake;
static bool up, inited, explicit_run;
static char manifest[1024];
static int frames, activated, nctrl = 1, config_after = 0;
static uint64_t last_set_activated;
static const char *held[8];
static float lsx, lsy, ltx;
static unsigned char led[3];
static unsigned short rum[2];

#define API __attribute__((visibility("default"), used))
API void *SteamAPI_SteamInput_v007(void) { return up ? &fake : NULL; }
API bool SteamAPI_ISteamInput_Init(void *s, bool e) { (void)s; inited = true; explicit_run = e; return true; }
API bool SteamAPI_ISteamInput_SetInputActionManifestFilePath(void *s, const char *p) { (void)s; strlcpy(manifest, p, sizeof manifest); return true; }
API void SteamAPI_ISteamInput_RunFrame(void *s, bool r) { (void)s; (void)r; frames++; }
API int SteamAPI_ISteamInput_GetConnectedControllers(void *s, uint64_t *h) { (void)s; for (int i = 0; i < nctrl; i++) h[i] = 0x1000 + i; return nctrl; }
static uint64_t hash(const char *n) { uint64_t h = 1469598103934665603ull; while (*n) h = (h ^ (unsigned char)*n++) * 1099511628211ull; return h; }
API uint64_t SteamAPI_ISteamInput_GetActionSetHandle(void *s, const char *n) { (void)s; return frames > config_after && !strcmp(n, "Gamepad") ? 77 : 0; }
API void SteamAPI_ISteamInput_ActivateActionSet(void *s, uint64_t h, uint64_t set) { (void)s; (void)h; activated++; last_set_activated = set; }
API uint64_t SteamAPI_ISteamInput_GetDigitalActionHandle(void *s, const char *n) { (void)s; return frames > config_after ? hash(n) : 0; }
API digital_t SteamAPI_ISteamInput_GetDigitalActionData(void *s, uint64_t h, uint64_t a) {
    (void)s; (void)h;
    for (int i = 0; held[i]; i++) if (hash(held[i]) == a) return (digital_t){true, true};
    return (digital_t){false, true};
}
API uint64_t SteamAPI_ISteamInput_GetAnalogActionHandle(void *s, const char *n) { (void)s; return frames > config_after ? hash(n) : 0; }
API analog_t SteamAPI_ISteamInput_GetAnalogActionData(void *s, uint64_t h, uint64_t a) {
    (void)s; (void)h;
    if (a == hash("left_stick")) return (analog_t){1, lsx, lsy, true};
    if (a == hash("left_trigger")) return (analog_t){1, ltx, 0, true};
    return (analog_t){1, 0, 0, true};
}
API int SteamAPI_ISteamInput_GetInputTypeForHandle(void *s, uint64_t h) { (void)s; return h == 0x1000 ? 10 /* Switch Pro */ : 13 /* PS5 */; }
API void SteamAPI_ISteamInput_SetLEDColor(void *s, uint64_t h, uint8_t r, uint8_t g, uint8_t b, unsigned f) { (void)s; (void)h; (void)f; led[0] = r; led[1] = g; led[2] = b; }
// Steam's layout binds every action on the first controller and none on the second (another layout chosen in Steam).
API int SteamAPI_ISteamInput_GetDigitalActionOrigins(void *s, uint64_t h, uint64_t set, uint64_t a, int *o) { (void)s; (void)set; (void)a; o[0] = 1; return h == 0x1000; }
API int SteamAPI_ISteamInput_GetAnalogActionOrigins(void *s, uint64_t h, uint64_t set, uint64_t a, int *o) { (void)s; (void)set; (void)a; o[0] = 1; return h == 0x1000; }
API void SteamAPI_ISteamInput_TriggerVibration(void *s, uint64_t h, unsigned short l, unsigned short r) { (void)s; (void)h; rum[0] = l; rum[1] = r; }

static float fl(const uint8_t *s, int off) { float f; memcpy(&f, s + off, 4); return f; }

int main(void) {
    printf("steam input\n");
    setenv("POE2_CONTROLLER_STEAM_MANIFEST", "/tmp/x/manifest.vdf", 1);
    si_pad_t p[SI_MAX];
    CHECK(si_poll(p, SI_MAX) == -1, "not available before Steam is initialised");
    up = true;
    struct timespec t = {0, 600 * 1000 * 1000};
    nanosleep(&t, NULL);  // retries are rate-limited to twice a second
    config_after = 3;     // the configuration "loads" a few frames later
    int n = si_poll(p, SI_MAX);
    CHECK(n == -1, "first poll once Steam is up: startup runs in the background, the game's thread doesn't wait");
    for (int i = 0; i < 200 && n == -1; i++) { struct timespec w = {0, 5 * 1000 * 1000}; nanosleep(&w, NULL); n = si_poll(p, SI_MAX); }
    CHECK(inited && explicit_run, "Init(true) called once Steam is up");
    CHECK(!strcmp(manifest, "/tmp/x/manifest.vdf"), "manifest path passed to Steam (%s)", manifest);
    CHECK(n == 1 && p[0].handle == 0x1000 && p[0].steam_type == 10, "one controller reported before actions resolve (n %d)", n);
    for (int i = 0; i < 6; i++) n = si_poll(p, SI_MAX);
    t.tv_nsec = 0; t.tv_sec = 1; nanosleep(&t, NULL);  // handle resolution retries once a second
    held[0] = "a"; held[1] = "dpad_left"; held[2] = "start"; held[3] = "rb"; held[4] = NULL;
    lsx = 0.5f; lsy = 1.5f; ltx = 0.4f;
    n = si_poll(p, SI_MAX);
    CHECK(activated > 0 && last_set_activated == 77, "action set activated for all controllers");
    CHECK(n == 1, "still one controller");
    CHECK(p[0].state[0] == (0x04 | 0x10), "D-pad left + Start in byte 0 (0x%02x)", p[0].state[0]);
    CHECK(p[0].state[1] == (0x04 | 0x02 | 0x40), "A + RB + LT pressed in byte 1 (0x%02x)", p[0].state[1]);
    CHECK(fl(p[0].state, 4) == 0.5f && fl(p[0].state, 8) == 1.0f, "left stick passed through, clamped (%.2f, %.2f)", fl(p[0].state, 4), fl(p[0].state, 8));
    CHECK(fl(p[0].state, 20) > 0.39f && fl(p[0].state, 20) < 0.41f, "left trigger value (%.2f)", fl(p[0].state, 20));
    held[0] = "rt_click"; held[1] = NULL; ltx = 0;
    n = si_poll(p, SI_MAX);
    CHECK(fl(p[0].state, 24) == 1.0f && (p[0].state[1] & 0x80), "full-pull click alone gives RT 1.0");
    nctrl = 2;
    n = si_poll(p, SI_MAX);
    CHECK(n == 2 && p[1].steam_type == 13 && si_type_playstation(13) && si_type_has_light(13), "second controller: DualSense, PlayStation icons, light bar");
    CHECK(!si_type_playstation(10) && !si_type_has_light(10), "Switch Pro: Xbox icons, no light bar");
    CHECK(strstr(logbuf, "Switch Pro Controller: Steam's layout binds all 20 actions") != NULL, "layout check: all actions bound on the Switch Pro");
    CHECK(strstr(logbuf, "binds only 0 of 20 actions") && strstr(logbuf, "PoE2 Mac gamepad"), "layout check: another layout in Steam is reported, with the fix");
    CHECK(strstr(logbuf, "Switch Pro Controller: first input received") != NULL, "first input logged once input arrives");
    si_set_light(0x1001, 10, 20, 30);
    si_rumble(0x1001, 1000, 2000);
    CHECK(led[0] == 10 && led[2] == 30 && rum[1] == 2000, "light bar and rumble forwarded to Steam");
    printf(fails ? "%d FAILED\n" : "all passed\n", fails);
    return fails != 0;
}
