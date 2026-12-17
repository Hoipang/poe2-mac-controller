// Game data reader: see bundles.h.
#include "bundles.h"

#include <ctype.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

enum { HDR_SIZE = 60, HDR_RAW_SIZE = 20, HDR_CHUNKS = 36, HDR_GRANULE = 40, MAX_CHUNK = 1 << 24, SLACK = 64 };

typedef struct {
    int fd;
    uint64_t raw_size;
    uint32_t chunks, granule;
    uint64_t *at;  // file offset of each chunk, plus one past the last
} bundle_t;

struct gb {
    char dir[1024];  // <game folder>/Bundles2
    gb_decompress_fn decompress;
    void *mem;  // the decoder's working memory, as the game gives it one per thread
    intptr_t mem_size;
    uint8_t *index;  // the decompressed index front: bundle table, then file table
    uint32_t nbundles;
    const uint8_t **name_at;  // each bundle's (name length, name)
    const uint8_t *files;  // file table: (hash u64, bundle u32, offset u32, size u32) each
    size_t nfiles;
};

static uint32_t u32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t u64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }

uint64_t gb_hash(const char *path) {  // MurmurHash64A, seed 0x1337b33f, of the lowercase UTF-8 path
    size_t len = strlen(path);
    uint8_t *s = malloc(len + 1);
    if (!s) return 0;
    for (size_t i = 0; i < len; i++) s[i] = (uint8_t)tolower((unsigned char)path[i]);
    const uint64_t m = 0xc6a4a7935bd1e995ull;
    uint64_t h = 0x1337b33full ^ (len * m);
    size_t i = 0;
    for (; i + 8 <= len; i += 8) {
        uint64_t k = u64(s + i);
        k *= m; k ^= k >> 47; k *= m;
        h ^= k; h *= m;
    }
    size_t rest = len & 7;
    if (rest) {
        for (size_t j = rest; j-- > 0;) h ^= (uint64_t)s[i + j] << (8 * j);
        h *= m;
    }
    h ^= h >> 47; h *= m; h ^= h >> 47;
    free(s);
    return h;
}

static bool full_pread(int fd, void *buf, size_t n, off_t at) {
    for (size_t done = 0; done < n;) {
        ssize_t r = pread(fd, (uint8_t *)buf + done, n - done, at + (off_t)done);
        if (r <= 0) return false;
        done += (size_t)r;
    }
    return true;
}

static void bundle_close(bundle_t *b) {
    if (b->fd >= 0) close(b->fd);
    free(b->at);
    *b = (bundle_t){.fd = -1};
}

static bool bundle_open(bundle_t *b, const char *file) {
    *b = (bundle_t){.fd = open(file, O_RDONLY | O_CLOEXEC)};
    uint8_t h[HDR_SIZE];
    if (b->fd < 0 || !full_pread(b->fd, h, sizeof h, 0)) { bundle_close(b); return false; }
    b->raw_size = u64(h + HDR_RAW_SIZE);
    b->chunks = u32(h + HDR_CHUNKS);
    b->granule = u32(h + HDR_GRANULE);
    if (!b->chunks || b->chunks > (1u << 20) || !b->granule || b->granule > MAX_CHUNK ||
        b->raw_size > (uint64_t)b->chunks * b->granule || b->raw_size <= (uint64_t)(b->chunks - 1) * b->granule) {
        bundle_close(b);
        return false;
    }
    uint32_t *sizes = malloc((size_t)b->chunks * 4);
    b->at = malloc(((size_t)b->chunks + 1) * 8);
    bool ok = sizes && b->at && full_pread(b->fd, sizes, (size_t)b->chunks * 4, HDR_SIZE);
    if (ok) {
        uint64_t at = HDR_SIZE + (uint64_t)b->chunks * 4;
        for (uint32_t i = 0; i < b->chunks; i++) {
            b->at[i] = at;
            ok &= sizes[i] > 0 && sizes[i] <= MAX_CHUNK;
            at += sizes[i];
        }
        b->at[b->chunks] = at;
    }
    free(sizes);
    if (!ok) bundle_close(b);
    return ok;
}

static uint32_t chunk_raw(const bundle_t *b, uint32_t i) {
    return i + 1 < b->chunks ? b->granule : (uint32_t)(b->raw_size - (uint64_t)i * b->granule);
}

// Bytes [from, from + n) of the decompressed bundle into out.
static bool bundle_slice(gb_t *g, const bundle_t *b, uint64_t from, size_t n, uint8_t *out) {
    if (from + n > b->raw_size) return false;
    uint8_t *comp = malloc(MAX_CHUNK + SLACK), *raw = malloc((size_t)b->granule + SLACK);
    bool ok = comp && raw;
    for (uint32_t i = (uint32_t)(from / b->granule); ok && n; i++) {
        uint64_t start = (uint64_t)i * b->granule;
        uint32_t want = chunk_raw(b, i), clen = (uint32_t)(b->at[i + 1] - b->at[i]);
        ok = full_pread(b->fd, comp, clen, (off_t)b->at[i]);
        if (ok) ok = g->decompress(comp, clen, raw, want, 0, 0, 0, NULL, 0, NULL, NULL, g->mem, g->mem_size, 3) == want;
        if (!ok) break;
        size_t off = (size_t)(from - start), take = want - off < n ? want - off : n;
        memcpy(out, raw + off, take);
        out += take; from += take; n -= take;
    }
    free(comp);
    free(raw);
    return ok;
}

gb_t *gb_open(const char *game_dir, gb_decompress_fn decompress, gb_memsize_fn memsize, char *why, size_t why_len) {
#define FAIL(...) do { snprintf(why, why_len, __VA_ARGS__); gb_close(g); bundle_close(&ix); return NULL; } while (0)
    bundle_t ix = {.fd = -1};
    gb_t *g = calloc(1, sizeof *g);
    if (!g) FAIL("out of memory");
    snprintf(g->dir, sizeof g->dir, "%s/Bundles2", game_dir);
    g->decompress = decompress;
    g->mem_size = memsize ? memsize(-1, -1) : 0;  // as the game does: enough for any compressor and size
    if (g->mem_size < 0 || g->mem_size > (256 << 20)) FAIL("unexpected decoder memory size %ld", (long)g->mem_size);
    if (g->mem_size && !(g->mem = malloc((size_t)g->mem_size))) FAIL("out of memory");
    char file[1100];
    snprintf(file, sizeof file, "%s/_.index.bin", g->dir);
    if (!bundle_open(&ix, file)) FAIL("can't read %s", file);
    // Bundle table, then file table: read the decompressed index front in growing steps.
    size_t have = 0, cap = 0;
    uint8_t *d = NULL;
#define NEED(n) do { size_t need_ = (n); if (need_ > ix.raw_size) FAIL("index too short"); \
        if (need_ > have) { size_t to_ = need_ + (4u << 20) < ix.raw_size ? need_ + (4u << 20) : (size_t)ix.raw_size; \
            if (to_ > cap) { uint8_t *nd_ = realloc(d, to_); if (!nd_) { free(d); FAIL("out of memory"); } d = nd_; cap = to_; } \
            if (!bundle_slice(g, &ix, have, to_ - have, d + have)) { free(d); FAIL("can't decompress the index"); } \
            have = to_; } } while (0)
    NEED(4);
    g->nbundles = u32(d);
    if (g->nbundles > (1u << 20)) { free(d); FAIL("bad bundle count"); }
    size_t o = 4;
    for (uint32_t i = 0; i < g->nbundles; i++) {
        NEED(o + 4);
        uint32_t len = u32(d + o);
        if (len > 4096) { free(d); FAIL("bad bundle name"); }
        o += 4 + len + 4;
    }
    NEED(o + 4);
    g->nfiles = u32(d + o);
    size_t files_at = o + 4, files_len = g->nfiles * 20;
    if (g->nfiles > (1u << 24)) { free(d); FAIL("bad file count"); }
    NEED(files_at + files_len);
    g->index = d;
    g->files = d + files_at;
    g->name_at = malloc(((size_t)g->nbundles + 1) * sizeof *g->name_at);
    if (!g->name_at) FAIL("out of memory");
    for (uint32_t i = 0, p = 4; i < g->nbundles; i++) { g->name_at[i] = d + p; p += 4 + u32(d + p) + 4; }
    bundle_close(&ix);
    return g;
#undef NEED
#undef FAIL
}

uint8_t *gb_read(gb_t *g, const char *path, size_t *size) {
    uint64_t h = gb_hash(path);
    const uint8_t *e = NULL;
    for (size_t i = 0; i < g->nfiles && !e; i++) if (u64(g->files + i * 20) == h) e = g->files + i * 20;
    if (!e) return NULL;
    uint32_t bi = u32(e + 8), off = u32(e + 12), len = u32(e + 16);
    if (bi >= g->nbundles || len > (256u << 20)) return NULL;
    const uint8_t *n = g->name_at[bi];
    char file[1400];
    snprintf(file, sizeof file, "%s/%.*s.bundle.bin", g->dir, (int)u32(n), (const char *)n + 4);
    bundle_t b;
    if (!bundle_open(&b, file)) return NULL;
    uint8_t *out = malloc(len ? len : 1);
    if (out && !bundle_slice(g, &b, off, len, out)) { free(out); out = NULL; }
    bundle_close(&b);
    if (out && size) *size = len;
    return out;
}

size_t gb_files(const gb_t *g) { return g ? g->nfiles : 0; }

void gb_close(gb_t *g) {
    if (!g) return;
    free(g->mem);
    free(g->index);
    free(g->name_at);
    free(g);
}
