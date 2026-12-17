// Rumble clips from the game's data (bundles.c, and xdev.c's table and clip reading), on a stand-in game folder:
// an index and a data bundle in the game's format, "compressed" with a stand-in for the game's Oodle decompressor.
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "../src/bundles.h"
#include "../src/xdev.h"

static int fails;
#define CHECK(c, ...) do { if (c) { printf("  ok   "); } else { printf("  FAIL "); fails++; } printf(__VA_ARGS__); printf("\n"); } while (0)

static char logged[4096];
void pg_log(const char *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    size_t n = strlen(logged);
    vsnprintf(logged + n, sizeof logged - n, fmt, ap);
    strlcat(logged, "\n", sizeof logged);
    va_end(ap);
}
uint64_t pads_steam_handle(uint32_t id) { return id == 1 ? 0x1000 : 0; }
static unsigned max_l, max_r;
void si_rumble(uint64_t h, uint16_t l, uint16_t r) { (void)h; if (l > max_l) max_l = l; if (r > max_r) max_r = r; }
static void sleep_ms(int ms) { struct timespec t = {ms / 1000, (long)(ms % 1000) * 1000000}; nanosleep(&t, NULL); }

// Stand-in "compression": a marker byte, then the bytes XOR 0x5a. Checks the arguments the game passes.
static int calls, bad_args;
static intptr_t fake_decompress(const void *comp, intptr_t clen, void *raw, intptr_t rlen, int fuzz, int crc, int verb,
                                void *base, intptr_t base_len, void *cb, void *cb_data, void *mem, intptr_t mem_len, int phase) {
    calls++;
    if (fuzz || crc || verb || base || base_len || cb || cb_data || !mem || mem_len != 4096 || phase != 3) bad_args++;
    const uint8_t *c = comp;
    if (clen != rlen + 1 || c[0] != 0x8c) return -1;
    for (intptr_t i = 0; i < rlen; i++) ((uint8_t *)raw)[i] = c[i + 1] ^ 0x5a;
    return rlen;
}
static intptr_t fake_memsize(int compressor, intptr_t raw_len) { return compressor == -1 && raw_len == -1 ? 4096 : -1; }

typedef struct { uint8_t *d; size_t n, cap; } buf_t;
static void put(buf_t *b, const void *p, size_t n) {
    if (b->n + n > b->cap) { b->cap = (b->n + n) * 2; b->d = realloc(b->d, b->cap); }
    memcpy(b->d + b->n, p, n); b->n += n;
}
static void put32(buf_t *b, uint32_t v) { put(b, &v, 4); }
static void put64(buf_t *b, uint64_t v) { put(b, &v, 8); }

static void write_bundle(const char *path, const uint8_t *raw, size_t n, uint32_t granule) {
    uint32_t chunks = (uint32_t)((n + granule - 1) / granule);
    buf_t b = {0};
    uint8_t hdr[60] = {0};
    uint64_t n64 = n;
    memcpy(hdr, &n, 4); memcpy(hdr + 20, &n64, 8); memcpy(hdr + 36, &chunks, 4); memcpy(hdr + 40, &granule, 4);
    put(&b, hdr, 60);
    for (uint32_t i = 0; i < chunks; i++) put32(&b, (uint32_t)((i + 1 < chunks ? granule : n - (size_t)i * granule) + 1));
    for (uint32_t i = 0; i < chunks; i++) {
        size_t len = i + 1 < chunks ? granule : n - (size_t)i * granule;
        uint8_t m = 0x8c;
        put(&b, &m, 1);
        for (size_t k = 0; k < len; k++) { uint8_t x = raw[(size_t)i * granule + k] ^ 0x5a; put(&b, &x, 1); }
    }
    FILE *f = fopen(path, "wb"); fwrite(b.d, 1, b.n, f); fclose(f); free(b.d);
}

static void utf16(buf_t *b, const char *s) {  // a table string: UTF-16, ending in 4 zero bytes
    for (; *s; s++) { uint16_t c = (uint8_t)*s; put(b, &c, 2); }
    put32(b, 0);
}

static void wav4(buf_t *b, int tone_channel) {  // 4 channels, 16-bit, 48 kHz, 0.5 s; a tone on one channel
    int frames = 24000;
    uint32_t data = (uint32_t)frames * 8, riff = 36 + data, fmtlen = 16, rate = 48000, byterate = rate * 8;
    uint16_t pcm = 1, ch = 4, align = 8, bits = 16;
    put(b, "RIFF", 4); put32(b, riff); put(b, "WAVEfmt ", 8); put32(b, fmtlen);
    put(b, &pcm, 2); put(b, &ch, 2); put32(b, rate); put32(b, byterate); put(b, &align, 2); put(b, &bits, 2);
    put(b, "data", 4); put32(b, data);
    for (int i = 0; i < frames; i++)
        for (int c = 0; c < 4; c++) { int16_t v = c == tone_channel ? (int16_t)(16000 * sinf(i * 2 * 3.14159265f * 50 / 48000)) : 0; put(b, &v, 2); }
}

static void row(uint8_t *r, const wchar_t *id, const wchar_t *clip) {  // a loaded row, as xdev reads it
    memset(r, 0, 48);
    int prio = 5, hz = 120; float strength = 1, smooth = 0.5f, gate = 0.05f;
    memcpy(r + 0x00, &id, 8); memcpy(r + 0x08, &clip, 8);
    memcpy(r + 0x10, &prio, 4); memcpy(r + 0x14, &strength, 4);
    memcpy(r + 0x1d, &hz, 4); memcpy(r + 0x21, &smooth, 4); memcpy(r + 0x25, &gate, 4);
}

int main(void) {
    printf("game data (rumble clips)\n");
    CHECK(gb_hash("Data/Balance/HapticEvents.datc64") == 0x850c9f0e7dca629cull && gb_hash("a") == 0xf8d232a19e90f23cull &&
          gb_hash("abcdefgh") == 0xc0fd347668f580d7ull && gb_hash("audio/haptics/x.wav") == 0x5339e81a1d02fe69ull,
          "path hash matches the reference tool (pathofexile-dat), any case");

    // The data bundle: the HapticEvents table, then two clips. Small chunks, so reads cross chunk boundaries.
    const char *paths[] = {"Audio/Haptics/Motor.wav", "Audio/Haptics/Other.wav", "Audio/Haptics/Missing.wav"};
    buf_t table = {0}, var = {0}, data = {0}, a = {0}, b = {0};
    uint8_t marker[8]; memset(marker, 0xbb, 8);
    put(&var, marker, 8);
    uint64_t at[3];
    for (int i = 0; i < 3; i++) { at[i] = var.n - 0; utf16(&var, paths[i]); }
    // Offsets count from the marker's start.
    put32(&table, 4);  // rows: Motor, Other, Missing, Motor again
    int order[4] = {0, 1, 2, 0};
    for (int i = 0; i < 4; i++) { put64(&table, 0); put64(&table, at[order[i]]); uint8_t rest[24] = {0}; put(&table, rest, sizeof rest); }
    put(&table, var.d, var.n);
    wav4(&a, 3);  // the 4th channel carries the motor signal
    wav4(&b, 0);  // only the 1st: nothing for the motors
    put(&data, table.d, table.n);
    size_t a_at = data.n; put(&data, a.d, a.n);
    size_t b_at = data.n; put(&data, b.d, b.n);

    // The index: one bundle; files (with an unrelated one); then empty folder tables.
    buf_t ix = {0};
    const char *bname = "Folders/data/haptics";
    put32(&ix, 1); put32(&ix, (uint32_t)strlen(bname)); put(&ix, bname, strlen(bname)); put32(&ix, (uint32_t)data.n);
    put32(&ix, 4);
    put64(&ix, gb_hash("Art/Unrelated.dds")); put32(&ix, 0); put32(&ix, 0); put32(&ix, 4);
    put64(&ix, gb_hash("Data/Balance/HapticEvents.datc64")); put32(&ix, 0); put32(&ix, 0); put32(&ix, (uint32_t)table.n);
    put64(&ix, gb_hash(paths[0])); put32(&ix, 0); put32(&ix, (uint32_t)a_at); put32(&ix, (uint32_t)a.n);
    put64(&ix, gb_hash(paths[1])); put32(&ix, 0); put32(&ix, (uint32_t)b_at); put32(&ix, (uint32_t)b.n);
    put32(&ix, 0);

    char dir[] = "/tmp/gamedata-test-XXXXXX", p[512];
    if (!mkdtemp(dir)) return 1;
    snprintf(p, sizeof p, "%s/Bundles2", dir); mkdir(p, 0755);
    snprintf(p, sizeof p, "%s/Bundles2/Folders", dir); mkdir(p, 0755);
    snprintf(p, sizeof p, "%s/Bundles2/Folders/data", dir); mkdir(p, 0755);
    snprintf(p, sizeof p, "%s/Bundles2/_.index.bin", dir); write_bundle(p, ix.d, ix.n, 16);
    snprintf(p, sizeof p, "%s/Bundles2/%s.bundle.bin", dir, bname); write_bundle(p, data.d, data.n, 1000);

    char why[256] = "";
    gb_t *g = gb_open(dir, fake_decompress, fake_memsize, why, sizeof why);
    CHECK(g && gb_files(g) == 4, "index read: 4 files (%s)", g ? "" : why);
    size_t n = 0;
    uint8_t *got = g ? gb_read(g, "data/balance/HAPTICEVENTS.datc64", &n) : NULL;
    CHECK(got && n == table.n && !memcmp(got, table.d, n), "a file read back exactly, across chunks, any case");
    free(got);
    got = g ? gb_read(g, paths[1], &n) : NULL;
    CHECK(got && n == b.n && !memcmp(got, b.d, n), "a file in the middle of the bundle read back exactly");
    free(got);
    CHECK(g && !gb_read(g, "Audio/Haptics/Nowhere.wav", &n), "a file not in the index: none");
    CHECK(calls > 0 && !bad_args, "decompressor called as the game calls it (no checks, its own working memory, all phases)");
    gb_close(g);

    char why2[256] = "";
    gb_t *none = gb_open("/nonexistent", fake_decompress, fake_memsize, why2, sizeof why2);
    CHECK(!none && strstr(why2, "can't read"), "no game data: fails with a reason (%s)", why2);
    snprintf(p, sizeof p, "%s/Bundles2/_.index.bin", dir);
    FILE *f = fopen(p, "r+b"); fseek(f, 60 + 4, SEEK_SET); fputc(0x00, f); fclose(f);  // first chunk's marker damaged
    write_bundle(p, ix.d, ix.n, 16);  // restore, then damage one chunk's bytes
    f = fopen(p, "r+b"); uint32_t chunks = (uint32_t)((ix.n + 15) / 16); fseek(f, 60 + chunks * 4, SEEK_SET); fputc(0x00, f); fclose(f);
    none = gb_open(dir, fake_decompress, fake_memsize, why2, sizeof why2);
    CHECK(!none && strstr(why2, "decompress"), "a chunk that doesn't decompress: fails cleanly (%s)", why2);
    write_bundle(p, ix.d, ix.n, 16);

    // The rumble side: the table's clips, their 4th channel, played on a row.
    xd_start_game(dir, fake_decompress, fake_memsize);
    for (int i = 0; i < 200 && xd_clips() < 2; i++) sleep_ms(10);
    CHECK(xd_clips() == 2, "2 clips loaded from the table's 3 paths (duplicates once, the missing one skipped): %u", xd_clips());
    CHECK(strstr(logged, "4 files indexed, 3 haptic events' clips, 1 skipped") != NULL, "logged what was read");
    static uint8_t motor[48], other[48];
    row(motor, L"Motor", L"Audio/Haptics/Motor.wav");
    row(other, L"Other", L"Audio/Haptics/Other.wav");
    xd_play(1, other, 1, 0);
    for (int i = 0; i < 20; i++) { xd_frame(); sleep_ms(10); }
    CHECK(max_l == 0 && max_r == 0, "a clip with a silent 4th channel: motors stay off");
    xd_stop(1, NULL);
    xd_play(1, motor, 1, 0);
    for (int i = 0; i < 20; i++) { xd_frame(); sleep_ms(10); }
    CHECK(max_l > 20000, "the 4th channel's tone drives the heavy motor (%u)", max_l);

    printf(fails ? "FAILED: %d\n" : "all passed\n", fails);
    return fails != 0;
}
