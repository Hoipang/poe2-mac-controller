// The "Controller" item: see options.h.
#include "options.h"

#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>
#include <wchar.h>

#include "log.h"
#include "patch.h"
#include "stats.h"

enum { DD_ITEMS = 0x5a0, DD_ITEMS_END = 0x5a8, DD_ITEM_SIZE = 16 };  // checked by signature (resolver.h)

// libc++ std::wstring, 24 bytes. Long form (heap buffer) when the top bit of the last word is set:
// {data, length, capacity | 1 << 63}; short form: the characters in place, the length in the last byte.
typedef struct { uint64_t word[3]; } game_wstring_t;
// A list entry's value: {type function, payload}; the payload's low byte is the input mode.
typedef struct { uint64_t type_fn, payload; } entry_value_t;
typedef uint64_t (*append_fn_t)(uint8_t *list, const game_wstring_t *label, entry_value_t *value, uint64_t a4, uint64_t a5);
typedef game_wstring_t (*label_fn_t)(uint32_t);                // 24-byte result: through x8
typedef struct { uint64_t vt, handle, spare[2]; } image_t;     // the game fills {vt, handle}; returned through x8
typedef image_t (*load_fn_t)(const void *path, uint64_t length, uint64_t zero);
typedef void (*set_icon_fn_t)(uint8_t *list, uint64_t entry, image_t *image);
typedef void (*release_fn_t)(uint64_t handle);
typedef struct { const void *path; uint64_t length; } icon_entry_t;

enum { MODE_CONTROLLER = 2, MODE_WASD = 4 };
static append_fn_t game_append;
static label_fn_t game_label;
static load_fn_t load_image;
static set_icon_fn_t set_icon;
static release_fn_t release_image;
static const icon_entry_t *icons;
static uint64_t img_vt;
static uint32_t controller_label_id, wasd_label_id;
static void (*game_delete)(void *);
static _Thread_local bool appending_ours;  // our own append: let it through untouched

static bool is_long(const game_wstring_t *s) { return (s->word[2] >> 63) != 0; }
static size_t ws_length(const game_wstring_t *s) { return is_long(s) ? (size_t)s->word[1] : (size_t)(s->word[2] >> 56); }
static const wchar_t *ws_chars(const game_wstring_t *s) { return is_long(s) ? (const wchar_t *)s->word[0] : (const wchar_t *)s->word; }
static void ws_release(game_wstring_t *s) { if (is_long(s) && game_delete) game_delete((void *)s->word[0]); }  // the game's heap

// Does text equal the game's label with this id (in the player's language)?
static bool label_matches(const game_wstring_t *text, uint32_t id) {
    game_wstring_t ref = game_label(id);
    const size_t n = ws_length(&ref);
    const bool same = ws_length(text) == n && wmemcmp(ws_chars(text), ws_chars(&ref), n) == 0;
    ws_release(&ref);
    return same;
}

static uint64_t entry_count(const uint8_t *list) {
    return (*(const uint64_t *)(list + DD_ITEMS_END) - *(const uint64_t *)(list + DD_ITEMS)) / DD_ITEM_SIZE;
}

// The icon, attached the way the list builder attaches each mode's icon after adding its entry.
static void give_icon(uint8_t *list, uint64_t entry, int mode) {
    const icon_entry_t *ic = &icons[mode];
    if (!ic->path || !ic->length) return;
    image_t img = load_image(ic->path, ic->length, 0);
    set_icon(list, entry, &img);
    img.vt = img_vt;
    if (img.handle) release_image(img.handle);
}

static bool icon_wanted(void) {  // on unless POE2_CONTROLLER_MENU_ICON=0
    static int wanted = -1;
    if (wanted < 0) { const char *v = getenv("POE2_CONTROLLER_MENU_ICON"); wanted = !(v && !strcmp(v, "0")); }
    return wanted;
}

// Adds the "Controller" entry, with the game's own label and icon for mode 2, right after the list's WASD entry.
static void append_controller(uint8_t *list, uint64_t type_fn) {
    STAT(ST_OPT_WASD);
    const uint64_t before = entry_count(list);
    game_wstring_t label = game_label(controller_label_id);
    entry_value_t value = {type_fn, MODE_CONTROLLER};
    appending_ours = true;
    const uint64_t entry = game_append(list, &label, &value, 1, 0);
    appending_ours = false;
    if (icon_wanted()) give_icon(list, entry, MODE_CONTROLLER);
    if (entry_count(list) > before) STAT(ST_OPT_ADDED);
    // Destroy the value as the game does after each append: its type function, called with operation 0.
    if (value.type_fn) ((void (*)(uint64_t, entry_value_t *, void *, void *, void *))value.type_fn)(0, &value, 0, 0, 0);
    ws_release(&label);
    static _Atomic bool said;
    if (!atomic_exchange(&said, true))
        pg_log("options: added \"Controller\" to the input method list (item %llu)", (unsigned long long)before);
}

// Stands in for the dropdown's append method (vtable slot 174).
static uint64_t on_append(uint8_t *list, const game_wstring_t *label, entry_value_t *value, uint64_t a4, uint64_t a5) {
    // Read before the call: the append may move from the value.
    const uint64_t type_fn = value ? value->type_fn : 0;
    const bool after_wasd = !appending_ours && type_fn && (uint8_t)value->payload == MODE_WASD && label &&
                            label_matches(label, wasd_label_id);
    const uint64_t result = game_append(list, label, value, a4, a5);
    if (after_wasd) append_controller(list, type_fn);
    return result;
}

// True if the icon entry for mode 2 is the game's controller icon (a check that the table is the one expected).
static bool is_gamepad_icon(const icon_entry_t *e) {
    static const wchar_t want[] = L"GamepadIcon";
    const size_t n = sizeof want / sizeof *want - 1;
    return e->path && e->length >= n && e->length < 256 && !wmemcmp((const wchar_t *)e->path + e->length - n, want, n);
}

bool options_install(const options_fns_t *f, const uint64_t *slots, int n) {
    game_append = (append_fn_t)f->list_append;
    game_label = (label_fn_t)f->label_fn;
    load_image = (load_fn_t)f->load_fn;
    set_icon = (set_icon_fn_t)f->set_icon_fn;
    release_image = (release_fn_t)f->release_fn;
    const uint32_t *labels = (const uint32_t *)f->label_table;
    icons = (const icon_entry_t *)f->icon_table;
    img_vt = f->img_vt;
    controller_label_id = labels[MODE_CONTROLLER];
    wasd_label_id = labels[MODE_WASD];
    if (!controller_label_id || !wasd_label_id || controller_label_id == wasd_label_id) { pg_log("options: label table not as expected: no \"Controller\" item"); return false; }
    if (!is_gamepad_icon(&icons[MODE_CONTROLLER])) { pg_log("options: icon table not as expected: no \"Controller\" item"); return false; }
    game_delete = (void (*)(void *))dlsym(RTLD_MAIN_ONLY, "_ZdlPv");
    if (!game_delete) { pg_log("options: game operator delete not found: no \"Controller\" item"); return false; }
    for (int k = 0; k < n; k++)
        if (*(const uint64_t *)slots[k] != f->list_append) { pg_log("options: dropdown slot %d holds an unexpected function: no \"Controller\" item", k); return false; }
    for (int k = 0; k < n; k++) {
        const uint64_t ours = (uint64_t)on_append;
        if (!patch_words((uint64_t *)slots[k], &ours, 1)) { pg_log("options: mprotect failed"); return false; }
    }
    return true;
}
