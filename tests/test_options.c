// The "Controller" item (options.c), with a stand-in for the game's dropdown: the Input tab adds mouse (1) and WASD
// (4) through vtable slot 174; other dropdowns add their own items, some with the value 4.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <wchar.h>

#include "options.h"
#include "stats.h"

void pg_log(const char *fmt, ...) { (void)fmt; }

static int fails;
#define CHECK(c, ...) do { bool ok_ = (c); printf("  %s ", ok_ ? "ok  " : "FAIL"); printf(__VA_ARGS__); printf("\n"); fails += !ok_; } while (0)

typedef struct { uint64_t w[3]; } test_wstring_t;
typedef struct { uint64_t type_fn, payload; } test_value_t;
enum { ID_MOUSE = 100, ID_WASD = 7248, ID_PAD = 6377, ID_OTHER = 5 };

// The game's operator delete, found by the library with dlsym(RTLD_MAIN_ONLY, "_ZdlPv").
static int deletes;
void game_delete(void *p) __asm__("__ZdlPv");
void game_delete(void *p) { deletes++; free(p); }

static test_wstring_t make(const wchar_t *t) {  // long form (heap), like the game's long labels
    test_wstring_t s;
    size_t n = wcslen(t);
    wchar_t *p = malloc((n + 1) * sizeof(wchar_t));
    wmemcpy(p, t, n + 1);
    s.w[0] = (uint64_t)p; s.w[1] = n; s.w[2] = (1ULL << 63) | (n + 1);
    return s;
}
static test_wstring_t fake_label(uint32_t id) {
    return make(id == ID_MOUSE ? L"Mouse" : id == ID_WASD ? L"WASD" : id == ID_PAD ? L"Controller" : L"Something else");
}
static const wchar_t *text(const test_wstring_t *s) { return (s->w[2] >> 63) ? (const wchar_t *)s->w[0] : (const wchar_t *)s; }

// The game's tables (label id and icon per input mode 0..4) and image helpers.
static const uint32_t label_ids[5] = {0, ID_MOUSE, ID_PAD, 0, ID_WASD};
static const wchar_t kb_icon[] = L"Art/2DArt/UIImages/Common/KeyboardIcon", pad_icon[] = L"Art/2DArt/UIImages/Common/GamepadIcon";
static struct { const void *p; uint64_t n; } icon_tab[5] = {
    {0, 0}, {kb_icon, sizeof kb_icon / 4 - 1}, {pad_icon, sizeof pad_icon / 4 - 1}, {0, 0}, {kb_icon, sizeof kb_icon / 4 - 1}};
static const char *img_vt_tag = "base";
typedef struct { uint64_t vt, handle, spare[2]; } img_t;
static int loads, releases;
static const wchar_t *icon_of[16];
static img_t load_image(const void *path, uint64_t n, uint64_t zero) {
    (void)n; (void)zero;
    loads++;
    img_t i = {0x1234, (uint64_t)path, {0, 0}};
    return i;
}
static void set_icon(uint8_t *d, uint64_t item, img_t *img) { (void)d; if (item < 16) icon_of[item] = (const wchar_t *)img->handle; }
static void release_image(uint64_t h) { (void)h; releases++; }

// Stand-in dropdown: items vector at +0x5a0 / +0x5a8, 16 bytes each.
typedef struct { wchar_t label[32]; uint8_t mode; uint64_t fn; } item_t;
static item_t items[16];
static int nitems, destroys;
static uint8_t dd[0x600];
static void value_fn(uint64_t op, test_value_t *v, void *a, void *b, void *c) { (void)v; (void)a; (void)b; (void)c; if (op == 0) destroys++; }
static uint64_t list_append(uint8_t *d, const test_wstring_t *label, test_value_t *val, uint64_t a4, uint64_t a5) {
    (void)a4; (void)a5;
    wcsncpy(items[nitems].label, text(label), 31);
    items[nitems].mode = (uint8_t)val->payload;
    items[nitems].fn = val->type_fn;
    nitems++;
    uint64_t *v = (uint64_t *)(d + 0x5a0);
    v[1] = v[0] + 16 * (uint64_t)nitems;
    return (uint64_t)(nitems - 1);  // the item, as set-icon takes it
}
typedef uint64_t (*add_fn)(uint8_t *, const test_wstring_t *, test_value_t *, uint64_t, uint64_t);

int main(void) {
    unsetenv("POE2_CONTROLLER_MENU_ICON");  // the default: icon on
    printf("options\n");
    // Two "vtables" in a page that is read-only like __DATA_CONST.
    uint64_t *vt = mmap(NULL, 16384, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0);
    vt[174] = vt[512 + 174] = (uint64_t)list_append;
    mprotect(vt, 16384, PROT_READ);
    uint64_t cells[2] = {(uint64_t)&vt[174], (uint64_t)&vt[512 + 174]};
    uint64_t wrong[1] = {(uint64_t)&vt[175]};
    options_fns_t f = {(uint64_t)list_append, (uint64_t)fake_label, (uint64_t)label_ids, (uint64_t)icon_tab,
                       (uint64_t)img_vt_tag, (uint64_t)load_image, (uint64_t)set_icon, (uint64_t)release_image};
    CHECK(!options_install(&f, wrong, 1), "refuses a slot that is not add-item");
    icon_tab[2].p = kb_icon;
    CHECK(!options_install(&f, cells, 2), "refuses an icon table whose controller entry isn't GamepadIcon");
    icon_tab[2].p = pad_icon;
    CHECK(options_install(&f, cells, 2), "install");
    CHECK(vt[174] != (uint64_t)list_append && vt[174] == vt[512 + 174], "slot 174 replaced in every dropdown vtable");
    add_fn add = (add_fn)vt[174];

    // The Input tab
    *(uint64_t *)(dd + 0x5a0) = 0x1000;
    test_wstring_t m = fake_label(ID_MOUSE), w = fake_label(ID_WASD);
    test_value_t v1 = {(uint64_t)value_fn, 1}, v4 = {(uint64_t)value_fn, 4};
    add(dd, &m, &v1, 1, 0);
    add(dd, &w, &v4, 1, 0);
    CHECK(nitems == 3, "Input Method list: mouse, WASD, + 1 item");
    CHECK(nitems == 3 && !wcscmp(items[2].label, L"Controller") && items[2].mode == 2 && items[2].fn == (uint64_t)value_fn,
          "item 3: \"Controller\" (the game's label), value 2, same value type as WASD");
    CHECK(destroys == 1, "the added value is destroyed after the call, as the game does");
    CHECK(icon_of[2] == pad_icon && loads == 1 && releases == 1, "item 3 gets the game's GamepadIcon, and the image handle is released");
    CHECK(stat_get(ST_OPT_WASD) == 1 && stat_get(ST_OPT_ADDED) == 1, "status counters: WASD seen 1, Controller added 1");

    // Other dropdowns
    nitems = 0;
    test_wstring_t o = fake_label(ID_OTHER);
    add(dd, &o, &v4, 1, 0);
    CHECK(nitems == 1, "another list with a value-4 item: unchanged");
    test_value_t none = {0, 4};
    add(dd, &w, &none, 1, 0);
    CHECK(nitems == 2, "WASD label without a value type: unchanged");
    int before = deletes;
    nitems = 0;
    add(dd, &w, &v4, 1, 0);
    CHECK(nitems == 2 && deletes > before, "label strings from the game are freed with the game's operator delete");

    printf(fails ? "%d FAILED\n" : "all passed\n", fails);
    return fails != 0;
}
