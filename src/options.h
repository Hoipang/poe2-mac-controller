// The "Controller" item in Options → Input → Input Method.
//
// The game builds that list from a list of input modes: for each mode, the label from a per-mode string-id table, an
// item added through the dropdown's vtable slot 174 (dropdown, const std::wstring *label, value *{fn, data}, 1, 0),
// then the icon from a per-mode icon table, attached with "set item icon". Both tables have an entry for controller
// (mode 2: "Controller" and GamepadIcon), but the Mac build's list of modes holds only mouse (1) and WASD (4).
//
// This wraps slot 174 in every dropdown vtable: when the WASD item is added (value 4 with the WASD label), mode 2 is
// added after it the way the builder adds each mode, label and icon from the game's own tables. Nothing else in the
// options is changed: with the input-mode parser fixed (gates.h), the game selects the item, saves the choice and
// switches on its own.
#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    uint64_t list_append;      // the dropdown add-item method (slot 174)
    uint64_t label_fn;      // std::wstring (via x8) from a string id
    uint64_t label_table;   // u32[5]: label string id per input mode
    uint64_t icon_table;    // {const wchar_t *, size_t}[5]: icon path per input mode
    uint64_t img_vt;        // image handle base vtable, stored before release
    uint64_t load_fn;       // image (via x8) from (path, length, 0)
    uint64_t set_icon_fn;   // (dropdown, item, image *)
    uint64_t release_fn;    // (handle)
} options_fns_t;

// Slid addresses; slots: the slot-174 cell of each dropdown vtable.
bool options_install(const options_fns_t *fns, const uint64_t *slots, int nslots);

// Whether the "Controller" item gets its icon (default on); call before options_install.
void options_set_menu_icon(bool on);
