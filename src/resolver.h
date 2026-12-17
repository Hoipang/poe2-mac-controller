// Finds the game addresses the library needs, by code signature (sigs.h). Shared by the library (running inside the game)
// and tools/verify.c (reading the executable on disk), so resolution can be checked without launching the game.
// All addresses here are unslid (as in a disassembler).
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include "sigs.h"

typedef struct {
    const uint8_t *text;       // bytes of __TEXT,__text
    uint64_t text_vm, text_size;
    struct { const uint8_t *bytes; uint64_t vm, size; } data[4];  // __DATA_CONST, __DATA
    int ndata;
    // Target (unslid) of the pointer stored in a data cell, or 0 if it is not a pointer into the image.
    uint64_t (*ptr_at)(const void *img, const uint8_t *cell);
    intptr_t slide;            // 0 offline
} image_t;

typedef struct {
    uint64_t fn[SIG_COUNT];    // function starts
    uint64_t mgr_vt;           // controller manager vtable base
    uint64_t parser_bp, parser_ret;
    uint64_t mode_byte;        // the input mode byte (read by the mode reader, written by INPUT_MODE_SET)
    int mgr_candidates;
    const char *error;         // first failure, NULL on success
    // Rumble (optional: a failure here leaves controllers working without rumble)
    bool haptics;
    const char *haptics_error;
    uint64_t player_tick;      // breakpoint: x0 = the local players' input object
    uint64_t pad_guard;        // byte: the assignment singleton is constructed
    uint64_t pad_obj;          // the assignment singleton: [+0x280] -> {u32 id, u8 valid}[2]
    uint64_t trigger_call;     // adaptive-trigger probe: the BL to the empty platform function (0 if not as expected)
    // "Controller" item in the Input Method list (optional)
    bool options;
    const char *options_error;
    uint64_t panel_bp;         // area panel fix: the constructor's store of "nothing selected" (0 if not as expected)
    const char *panel_error;
    uint64_t list_append;         // dropdown method (vtable slot DROPDOWN_SLOT_ADD)
    uint64_t label_fn;         // string by id, returned via x8 (std::wstring)
    uint64_t label_table;      // u32 label string id per input mode (0..4): [2] "Controller", [4] the WASD label
    uint64_t icon_table;       // {const wchar_t *path, size_t length} per input mode (0..4): [2] GamepadIcon
    uint64_t img_vt;           // image handle base vtable (stored before releasing the handle)
    uint64_t load_fn, set_icon_fn, release_fn;  // image from path; set an item's icon; release an image handle
    int ndropdown;
    uint64_t dropdown_slot[8]; // addresses of the slot-174 cells of every dropdown vtable
} targets_t;

static inline uint32_t rs_word(const image_t *im, uint64_t vm) {
    uint32_t w;
    memcpy(&w, im->text + (vm - im->text_vm), 4);
    return w;
}
static inline bool rs_in_text(const image_t *im, uint64_t vm, uint64_t len) {
    return vm >= im->text_vm && vm + len <= im->text_vm + im->text_size && !(vm & 3);
}

// Every signature must match exactly once.
static bool rs_find_sig(const image_t *im, const codesig_t *s, uint64_t *out) {
    const uint32_t anchor = s->w[s->anchor];
    uint64_t found = 0;
    int hits = 0;
    const uint64_t nw = im->text_size / 4;
    for (uint64_t i = s->anchor; i + (s->n - s->anchor) <= nw; i++) {
        uint32_t w;
        memcpy(&w, im->text + 4 * i, 4);
        if (w != anchor) continue;
        uint64_t st = i - s->anchor;
        bool ok = true;
        for (uint32_t k = 0; k < s->n && ok; k++) {
            uint32_t c;
            memcpy(&c, im->text + 4 * (st + k), 4);
            ok = (c & s->m[k]) == (s->w[k] & s->m[k]);
        }
        if (ok) { hits++; found = im->text_vm + 4 * st; }
    }
    if (hits == 1) *out = found;
    return hits == 1;
}

static bool rs_check_site(const image_t *im, uint64_t fn, uint32_t off, uint32_t word) {
    return fn && rs_in_text(im, fn + off, 4) && rs_word(im, fn + off) == word;
}

// ADRP at a, ADD at a+4 (same register): the address they form.
static uint64_t rs_adrp_add(const image_t *im, uint64_t a) {
    uint32_t p = rs_word(im, a), q = rs_word(im, a + 4);
    if ((p & 0x9F000000) != 0x90000000 || (q & 0xFFC00000) != 0x91000000 || ((q >> 5) & 31) != (p & 31)) return 0;
    int64_t imm = (int64_t)((((uint64_t)(p >> 5) & 0x7FFFF) << 2) | ((p >> 29) & 3));
    imm = (int64_t)((uint64_t)imm << 43) >> 43;
    return ((a & ~0xFFFULL) + (uint64_t)(imm << 12)) + ((q >> 10) & 0xFFF);
}

// BL at a: its target, or 0.
static uint64_t rs_bl(const image_t *im, uint64_t a) {
    if (!rs_in_text(im, a, 4)) return 0;
    uint32_t w = rs_word(im, a);
    if ((w & 0xFC000000) != 0x94000000) return 0;
    int64_t imm = (int64_t)((uint64_t)(w & 0x3FFFFFF) << 38) >> 36;
    return a + (uint64_t)imm;
}

// Rumble targets. The singleton getter is an ordinary function-local static (dozens are identical), so it is reached
// through a unique caller and then checked instruction by instruction.
static void rs_resolve_haptics(const image_t *im, targets_t *t) {
    static const int need[] = {SIG_PLAYER_TICK, SIG_HAPTIC_PLAY, SIG_HAPTIC_STOP, SIG_HEARTBEAT, SIG_PAD_USER};
    for (unsigned k = 0; k < sizeof need / sizeof *need; k++)
        if (!t->fn[need[k]]) { t->haptics_error = SIGS[need[k]].name; return; }
#define SITE(name) rs_check_site(im, t->fn[SITE_##name##_SIG], SITE_##name##_OFF, SITE_##name##_WORD)
    if (!SITE(TICK_OBJ)) { t->haptics_error = "player tick layout"; return; }
    if (!SITE(HP_OBJ) || !SITE(HP_DEVS) || !SITE(HP_SCALE) || !SITE(HP_CALL) || !SITE(HS_CALL)) { t->haptics_error = "haptic device layout"; return; }
    if (!SITE(HB_ROWS) || !SITE(HB_CAT)) { t->haptics_error = "haptic rows layout"; return; }
#undef SITE
    uint64_t get = rs_bl(im, t->fn[SITE_PAD_GET_SIG] + SITE_PAD_GET_OFF), of = rs_bl(im, t->fn[SITE_PLAYER_PAD_LOOKUP_SIG] + SITE_PLAYER_PAD_LOOKUP_OFF);
    if (!get || !of || !rs_in_text(im, get, 0x24) || !rs_in_text(im, of, 0x10)) { t->haptics_error = "controller assignment calls"; return; }
    // getter: ... adrp/add guard; ldaprb w8, [x8]; tbz w8, #0, ...; adrp/add x0, object
    // lookup: cmp x1, #1; b.hi; ldr x8, [x0, #0x280]; ldr x0, [x8, x1, lsl #3]
    if (rs_word(im, get + 0x14) != 0x38BFC108 || (rs_word(im, get + 0x18) & 0xFFF8001F) != 0x36000008 ||
        rs_word(im, of) != 0xF100043F || rs_word(im, of + 8) != 0xF9414008 || rs_word(im, of + 0xC) != 0xF8617900) {
        t->haptics_error = "controller assignment layout"; return;
    }
    t->pad_guard = rs_adrp_add(im, get + 0xC);
    t->pad_obj = rs_adrp_add(im, get + 0x1C);
    if (!t->pad_guard || !t->pad_obj) { t->haptics_error = "controller assignment singleton"; return; }
    t->player_tick = t->fn[SIG_PLAYER_TICK];
    uint64_t call = t->fn[SITE_TRIG_CALL_SIG] + SITE_TRIG_CALL_OFF, empty = rs_bl(im, call);
    if (empty && rs_word(im, empty) == 0xD65F03C0) t->trigger_call = call;  // ret
    t->haptics = true;
}

// The area panel fix: the constructor's store of the "nothing selected" number, checked against the game's own reset,
// which writes the same number to the same field and 0 to the pointer before it.
static void rs_resolve_panel(const image_t *im, targets_t *t) {
    if (!t->fn[SIG_AREA_UI_CTOR]) { t->panel_error = "AREA_UI_CTOR"; return; }
    if (!t->fn[SIG_SELECTION_CLEAR]) { t->panel_error = "SELECTION_CLEAR"; return; }
#define SITE(name) rs_check_site(im, t->fn[SITE_##name##_SIG], SITE_##name##_OFF, SITE_##name##_WORD)
    if (!SITE(PC_NONE_MOV) || !SITE(PC_NONE_STR) || !SITE(PR_NONE_STR) || !SITE(PR_SEL_ADD)) { t->panel_error = "area panel layout"; return; }
#undef SITE
    t->panel_bp = t->fn[SITE_PC_NONE_STR_SIG] + SITE_PC_NONE_STR_OFF;
}

// The "Controller" item: the dropdown method that adds items, every dropdown vtable using it, and the label.
static void rs_resolve_options(const image_t *im, targets_t *t) {
    if (!t->fn[SIG_LIST_APPEND]) { t->options_error = "LIST_APPEND"; return; }
    if (!t->fn[SIG_MODE_LIST]) { t->options_error = "MODE_LIST"; return; }
#define SITE(name) rs_check_site(im, t->fn[SITE_##name##_SIG], SITE_##name##_OFF, SITE_##name##_WORD)
    if (!SITE(DD_END) || !SITE(DD_BEGIN) || !SITE(ML_MODE) || !SITE(ML_ADD)) { t->options_error = "dropdown item layout"; return; }
#undef SITE
#define AT(name) (t->fn[SITE_##name##_SIG] + SITE_##name##_OFF)
    t->label_table = rs_adrp_add(im, AT(ML_LABELS));
    t->icon_table = rs_adrp_add(im, AT(ML_ICONS));
    uint64_t vt = rs_adrp_add(im, AT(ML_IMG_VT));
    t->img_vt = vt ? vt + 0x10 : 0;
    t->label_fn = rs_bl(im, AT(ML_LABEL_FN));
    t->load_fn = rs_bl(im, AT(ML_LOAD));
    t->set_icon_fn = rs_bl(im, AT(ML_SET_ICON));
    t->release_fn = rs_bl(im, AT(ML_RELEASE));
#undef AT
    if (!t->label_table || !t->icon_table || !t->img_vt || !t->label_fn || !t->load_fn || !t->set_icon_fn || !t->release_fn) {
        t->options_error = "input method list builder";
        return;
    }
    t->list_append = t->fn[SIG_LIST_APPEND];
    // Dropdown vtables: slot 174 is LIST_APPEND and slot 196 the same select method in all of them.
    uint64_t select = 0;
    for (int d = 0; d < im->ndata; d++) {
        const uint8_t *b = im->data[d].bytes;
        const uint64_t span = 8 * (DROPDOWN_SLOT_SELECT - DROPDOWN_SLOT_ADD);
        for (uint64_t off = 0; off + span + 8 <= im->data[d].size; off += 8) {
            if (im->ptr_at(im, b + off) != t->list_append) continue;
            uint64_t sel = im->ptr_at(im, b + off + span);
            if (!sel || (select && sel != select)) continue;
            select = sel;
            if (t->ndropdown == 8) { t->options_error = "too many dropdown vtables"; return; }
            t->dropdown_slot[t->ndropdown++] = im->data[d].vm + off;
        }
    }
    if (!t->ndropdown) { t->options_error = "dropdown vtables"; return; }
    t->options = true;
}

// The controller manager vtable: PADMGR_NSLOTS consecutive slots pointing at code identical to the Mac stubs.
static void rs_find_mgr(const image_t *im, targets_t *t) {
    for (int d = 0; d < im->ndata; d++) {
        const uint8_t *b = im->data[d].bytes;
        for (uint64_t off = 0; off + 8 * PADMGR_NSLOTS <= im->data[d].size; off += 8) {
            bool ok = true;
            for (int k = 0; k < PADMGR_NSLOTS && ok; k++) {
                uint64_t tgt = im->ptr_at(im, b + off + 8 * (uint64_t)k);
                ok = tgt && rs_in_text(im, tgt, 4 * PADMGR_PLACEHOLDERS[k].n);
                for (uint32_t j = 0; ok && j < PADMGR_PLACEHOLDERS[k].n; j++) ok = rs_word(im, tgt + 4 * j) == PADMGR_PLACEHOLDERS[k].w[j];
            }
            if (ok) { t->mgr_candidates++; t->mgr_vt = im->data[d].vm + off - 8 * PADMGR_FIRST_SLOT; }
        }
    }
}

static bool resolve_targets(const image_t *im, targets_t *t) {
    memset(t, 0, sizeof *t);
    for (int s = 0; s < SIG_COUNT; s++)
        if (!rs_find_sig(im, &SIGS[s], &t->fn[s])) {
            t->fn[s] = 0;
            if (s < SIG_FIRST_OPTIONAL) { t->error = SIGS[s].name; return false; }
        }
#define SITE(name) rs_check_site(im, t->fn[SITE_##name##_SIG], SITE_##name##_OFF, SITE_##name##_WORD)
    if (!SITE(PARSER_BP) || !SITE(PARSER_RET)) { t->error = "parser sites"; return false; }
    if (!SITE(PADMGR_ON) || !SITE(PADMGR_OFF)) { t->error = "manager listener offsets"; return false; }
    if (!SITE(LSN_SIZE) || !SITE(LSN_CALL)) { t->error = "listener record layout"; return false; }
#undef SITE
    t->parser_bp = t->fn[SITE_PARSER_BP_SIG] + SITE_PARSER_BP_OFF;
    t->parser_ret = t->fn[SITE_PARSER_RET_SIG] + SITE_PARSER_RET_OFF;
    t->mode_byte = rs_adrp_add(im, t->fn[SITE_MODE_ADRP_SIG] + SITE_MODE_ADRP_OFF);
    if (!t->mode_byte) { t->error = "mode byte"; return false; }
    rs_find_mgr(im, t);
    if (t->mgr_candidates != 1) { t->error = "controller manager vtable"; return false; }
    rs_resolve_haptics(im, t);
    rs_resolve_options(im, t);
    rs_resolve_panel(im, t);
    return true;
}
