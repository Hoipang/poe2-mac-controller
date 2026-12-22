// The Windows Xbox haptics device copy (xdev.c): envelope, priority, playback, loop, stop, with stand-ins for Steam.
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/stat.h>
#include <unistd.h>

#include "../src/xdev.h"

static int fails;
#define CHECK(c, ...) do { if (c) { printf("  ok   "); } else { printf("  FAIL "); fails++; } printf(__VA_ARGS__); printf("\n"); } while (0)

void pg_log(const char *fmt, ...) { (void)fmt; }
uint64_t pads_steam_handle(uint32_t id) { return id == 1 ? 0x1000 : 0; }
static int sends; static unsigned last_l, last_r, max_l, max_r;
void si_rumble(uint64_t h, uint16_t l, uint16_t r) { (void)h; sends++; last_l = l; last_r = r; if (l > max_l) max_l = l; if (r > max_r) max_r = r; }
static void sleep_ms(int ms) { struct timespec t = {ms / 1000, (long)(ms % 1000) * 1000000}; nanosleep(&t, NULL); }

// A row as in HapticEvents.dat (packed), with UTF-32 strings.
static void row(uint8_t *r, const wchar_t *id, const wchar_t *clip, int prio, float strength, int loop, int cat, int hz, float smooth, float gate) {
    memset(r, 0, 48);
    memcpy(r + 0x00, &id, 8); memcpy(r + 0x08, &clip, 8);
    memcpy(r + 0x10, &prio, 4); memcpy(r + 0x14, &strength, 4); r[0x18] = (uint8_t)loop;
    memcpy(r + 0x19, &cat, 4); memcpy(r + 0x1d, &hz, 4); memcpy(r + 0x21, &smooth, 4); memcpy(r + 0x25, &gate, 4);
}

static void wav(const char *path, const int16_t *x, int n) {  // mono 16-bit 48 kHz
    FILE *f = fopen(path, "wb");
    uint32_t rate = 48000, byterate = 96000, data = (uint32_t)n * 2, riff = 36 + data, fmtlen = 16;
    uint16_t pcm = 1, ch = 1, align = 2, bits = 16;
    fwrite("RIFF", 1, 4, f); fwrite(&riff, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&fmtlen, 4, 1, f);
    fwrite(&pcm, 2, 1, f); fwrite(&ch, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&byterate, 4, 1, f); fwrite(&align, 2, 1, f); fwrite(&bits, 2, 1, f);
    fwrite("data", 1, 4, f); fwrite(&data, 4, 1, f); fwrite(x, 2, (size_t)n, f); fclose(f);
}

int main(void) {
    printf("xbox haptics device\n");
    // Envelope: silence, a smooth tone, and isolated clicks.
    static int16_t x[48000];
    uint16_t l[200], r[200];
    int n = xd_envelope(x, 4800, 48000, 120, 0.5f, 0.05f, l, r, 200);
    CHECK(n == 12, "100 ms at 120 Hz: 12 frames of 400 samples (%d)", n);
    CHECK(l[5] == 0 && r[5] == 0, "silence: motors off");
    for (int i = 0; i < 48000; i++) x[i] = (int16_t)(16000 * sinf(i * 2 * 3.14159265f * 50 / 48000));  // smooth 50 Hz
    n = xd_envelope(x, 48000, 48000, 120, 0.5f, 0.05f, l, r, 200);
    CHECK(n == 120 && l[60] > 25000 && l[60] < 34000 && r[60] == 0, "smooth tone: heavy motor ~ amplitude (%u), light motor off (%u)", l[60], r[60]);
    memset(x, 0, sizeof x);
    for (int i = 0; i < 48000; i += 400) x[i + 200] = 20000;  // a click in every frame: sudden jumps
    n = xd_envelope(x, 48000, 48000, 120, 0.5f, 0.05f, l, r, 200);
    CHECK(l[60] < r[60] && r[60] > 15000, "clicks: light motor (%u) above heavy (%u)", r[60], l[60]);
    n = xd_envelope(x, 48000, 48000, 120, 0.5f, 0.99f, l, r, 200);
    CHECK(l[60] == 0 && r[60] == 0, "gate above the level: motors off");

    // Playback with clips on disk.
    char dir[] = "/tmp/xdev-test-XXXXXX";
    if (!mkdtemp(dir)) return 1;
    char p[256];
    snprintf(p, sizeof p, "%s/Audio", dir); mkdir(p, 0755);
    snprintf(p, sizeof p, "%s/Audio/Haptics", dir); mkdir(p, 0755);
    for (int i = 0; i < 48000; i++) x[i] = (int16_t)(16000 * sinf(i * 2 * 3.14159265f * 50 / 48000));
    snprintf(p, sizeof p, "%s/Audio/Haptics/Tone.wav", dir); wav(p, x, 24000);   // 500 ms: long enough for slow sleeps on a busy machine
    snprintf(p, sizeof p, "%s/Audio/Haptics/Long.wav", dir); wav(p, x, 48000);   // 1 s
    setenv("POE2_CONTROLLER_HAPTICS_DIR", dir, 1);
    xd_start();
    for (int i = 0; i < 100 && xd_clips() < 2; i++) sleep_ms(10);
    CHECK(xd_clips() == 2, "clips loaded in the background (%u)", xd_clips());

    static uint8_t hit[48], beat[48], menu[48], big[48];
    row(hit, L"Hit", L"Audio/Haptics/Tone.wav", 8, 0.5f, 0, 1, 120, 0.5f, 0.05f);
    row(beat, L"Beat", L"Audio/Haptics/Long.wav", 100, 1.0f, 1, 1, 120, 0.5f, 0.05f);
    row(menu, L"Menu", L"Audio/Haptics/Tone.wav", 2, 1.0f, 0, 2, 120, 0.5f, 0.05f);
    row(big, L"Big", L"Audio/Haptics/Missing.wav", 9, 1.0f, 0, 1, 120, 0.5f, 0.05f);

    xd_play(1, hit, 1.0f, 0.0f);
    for (int i = 0; i < 6; i++) { sleep_ms(10); xd_frame(); }
    CHECK(sends > 0 && max_l > 9000 && max_l <= 17000, "one-shot: envelope x level 0.5 sent (peak %u)", max_l);
    sleep_ms(550); xd_frame();
    CHECK(last_l == 0 && last_r == 0, "one-shot: motors off at the clip's end");

    max_l = max_r = 0;
    xd_play(1, hit, 1.0f, 1.0f);  // pan 1: heavy x2, light x0
    for (int i = 0; i < 5; i++) { sleep_ms(10); xd_frame(); }
    CHECK(max_l > 20000 && max_r == 0, "pan: heavy motor (1 + |pan|), light motor (1 - |pan|) (%u, %u)", max_l, max_r);
    xd_stop(1, NULL); xd_frame();

    xd_play(1, beat, 1.0f, 0.0f);
    xd_play(1, menu, 1.0f, 0.0f);  // lower priority: ignored
    sleep_ms(50); xd_frame();
    unsigned during = last_l;
    sleep_ms(1100); xd_frame(); sleep_ms(30); xd_frame();
    CHECK(during > 20000 && last_l > 20000, "loop keeps playing past the clip's end; a lower priority effect doesn't replace it");
    xd_update(1, beat, 0.5f, 0.0f);
    sleep_ms(30); xd_frame();
    CHECK(last_l > 10000 && last_l < 18000, "update scales the running loop (%u)", last_l);
    xd_stop_category(1, 2);
    sleep_ms(20); xd_frame();
    CHECK(last_l > 0, "stop of another category leaves it");
    xd_stop_category(1, 1);
    xd_frame();
    CHECK(last_l == 0 && last_r == 0, "stop of its category: motors off");

    // A boss fight: three loops start, the game stops them in another order; the motors go off once all are stopped.
    static uint8_t loop_a[48], loop_b[48], loop_c[48];
    row(loop_a, L"BossA", L"Audio/Haptics/Tone.wav", 50, 0.5f, 1, 1, 120, 0.5f, 0.05f);
    row(loop_b, L"BossB", L"Audio/Haptics/Tone.wav", 50, 0.7f, 1, 1, 120, 0.5f, 0.05f);
    row(loop_c, L"BossC", L"Audio/Haptics/Tone.wav", 50, 0.9f, 1, 1, 120, 0.5f, 0.05f);
    xd_play(1, loop_a, 1.0f, 0.0f); xd_play(1, loop_b, 1.0f, 0.0f); xd_play(1, loop_c, 1.0f, 0.0f);
    sleep_ms(30); xd_frame();
    CHECK(last_l > 0, "three boss loops: the strongest plays (%u)", last_l);
    xd_stop(1, loop_a); sleep_ms(20); xd_frame();
    xd_stop(1, loop_c); sleep_ms(20); xd_frame();
    CHECK(last_l > 0, "two of them stopped out of order: the one left plays (%u)", last_l);
    xd_stop(1, loop_b); sleep_ms(20); xd_frame();
    CHECK(last_l == 0 && last_r == 0, "all stopped: motors off");

    static uint8_t nan_row[48];
    row(nan_row, L"Nan", L"Audio/Haptics/Tone.wav", 50, NAN, 0, 1, 120, 0.5f, 0.05f);
    max_l = max_r = 0;
    xd_play(1, nan_row, 1.0f, NAN);
    for (int i = 0; i < 3; i++) { sleep_ms(10); xd_frame(); }
    CHECK(max_l == 0 && max_r == 0, "a row with NaN strength and direction: motors stay off");
    xd_stop(1, NULL); xd_frame();
    int before = sends;
    xd_play(1, big, 1.0f, 0.0f);
    sleep_ms(20); xd_frame();
    CHECK(sends <= before + 1 && last_l == 0, "clip missing: nothing plays (as on Windows)");
    xd_play(2, hit, 1.0f, 0.0f);
    before = sends; sleep_ms(20); xd_frame();
    CHECK(sends == before, "no Steam controller behind the id: nothing sent");
    printf(fails ? "%d FAILED\n" : "all passed\n", fails);
    return fails != 0;
}
