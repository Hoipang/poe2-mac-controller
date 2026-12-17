#!/usr/bin/env python3
"""Generate src/sigs.h: masked code signatures for the few game functions the library needs.

usage: python3 -I tools/gen_sigs.py "<path to 'Path of Exile 2' executable>" > src/sigs.h

A signature is a run of instruction words from a function start. Immediates that move between builds are masked:
BL/B targets outside the run, ADRP pages, and the imm12 of an ADD/LDR that consumes an ADRP result. Branches that stay
inside the run are kept, so offsets inside a matched function (breakpoint sites, return paths) stay valid. Each
signature must match exactly once in __text of the reference build; the generator fails otherwise.
"""
import re
import subprocess
import sys

# name, reference address, number of words, comment
TARGETS = [
    ("SUPPORT",  0x1020799B8, 24,  "is input mode supported? (mode) -> bool; the Mac build accepts only {1, 4}"),
    ("PARSER",   0x1020797E0, 111, "GENERAL/user_input_mode -> mode; the Mac build discards the \"gamepad\" match"),
    ("ALLOC",    0x10331B478, 32,  "game allocator (tag, size, align, 0, 1)"),
    ("PADS_ATTACH", 0x1036E2594, 18,  "links the input system to the controller manager's connected/disconnected lists"),
    ("INPUT_MODE_SET", 0x1027C5074, 31,  "sets the input mode byte and notifies its listeners"),
    # Optional (rumble): if any of these stop matching after a game update, controllers still work without rumble.
    ("PLAYER_TICK", 0x100818D44, 16, "per-frame update of the local players' input object (x0), which owns the haptics"),
    ("HAPTIC_PLAY", 0x100814A14, 65, "PlayHapticEvent: row lookup, category/intensity settings, device->play(row, params)"),
    ("HAPTIC_STOP", 0x100814B64, 45, "StopHapticEvent: device->stop(row)"),
    ("HEARTBEAT",   0x100827044, 45, "plays one of the haptics object's cached rows (the low-life heartbeat)"),
    ("PAD_USER",    0x10081E6F0, 24, "trigger effect for a player: calls the assignment singleton's getter and lookup"),
    # Optional (the "Controller" item in Options → Input → Input Method)
    ("LIST_APPEND",    0x103984B28, 32, "dropdown: add item (dropdown, const wstring *label, value *{fn, data}, 1, 0); vtable slot 174"),
    ("MODE_LIST",   0x101277C7C, 60, "Input Method list builder: per mode, label from the label-id table, add item, icon from the icon table"),
    # Optional (the area panel fix: a game bug that controller mode reaches)
    ("AREA_UI_CTOR",  0x10192E060, 40, "area panel constructor: sets the selection number to none but never the selection pointer"),
    ("SELECTION_CLEAR", 0x101945AE0, 14, "the game's own selection reset: number = none, pointer = 0"),
    # Optional (rumble clips): the game's own Oodle decompressor, to read the clips from its data files
    ("OODLE_DECOMPRESS", 0x100069BB8, 24, "OodleLZ_Decompress(comp, compLen, raw, rawLen, fuzz, crc, verbosity, base, baseLen, cb, cbData, mem, memLen, phase)"),
    ("OODLE_MEMSIZE",    0x100068A7C, 12, "OodleLZDecoder_MemorySizeNeeded(compressor, rawLen); the game asks with (-1, -1)"),
]
EXTRA_MASKS = {}
OPTIONAL_FROM = "PLAYER_TICK"
# Offsets inside matched functions (reference build), checked again at runtime against the exact words below.
SITES = {
    "PARSER_BP":  ("PARSER", 0x104, 0x39407FE9, "ldrb w9, [sp, #0x1f]  - right after the discarded \"gamepad\" compare"),
    "PARSER_RET": ("PARSER", 0x184, 0x39C07FE8, "ldrsb w8, [sp, #0x1f] - common return path: frees the string, returns w19"),
    "PADMGR_ON":     ("PADS_ATTACH", 0x24, 0x91002100, "add x0, x8, #0x8     - manager 'connected' listener list"),
    "PADMGR_OFF":    ("PADS_ATTACH", 0x34, 0x91022100, "add x0, x8, #0x88    - manager 'disconnected' listener list"),
    "LSN_SIZE":   ("INPUT_MODE_SET", 0x58, 0xF9400908, "ldr x8, [x8, #0x10]  - listener record: size method"),
    "LSN_CALL":   ("INPUT_MODE_SET", 0x74, 0xF9401108, "ldr x8, [x8, #0x20]  - listener record: notify method"),
    "MODE_ADRP":  ("INPUT_MODE_SET", 0x14, None,       "adrp x8, <mode byte page>"),
    "TICK_OBJ":   ("PLAYER_TICK", 0x3C, 0xBD46BC01, "ldr s1, [x0, #0x6bc]  - x0 is the players' input object"),
    "HP_OBJ":     ("HAPTIC_PLAY", 0x94, 0xF9431A80, "ldr x0, [x20, #0x630] - players' input object -> haptics object"),
    "HP_DEVS":    ("HAPTIC_PLAY", 0x9C, 0x9100C014, "add x20, x0, #0x30    - haptics object: per-player devices"),
    "HP_SCALE":   ("HAPTIC_PLAY", 0xE4, 0xBD400801, "ldr s1, [x0, #8]      - device: intensity scale"),
    "HP_CALL":    ("HAPTIC_PLAY", 0xF4, 0xF9401108, "ldr x8, [x8, #0x20]   - device vtable: play"),
    "HS_CALL":    ("HAPTIC_STOP", 0xAC, 0xF9401908, "ldr x8, [x8, #0x30]   - device vtable: stop"),
    "HB_ROWS":    ("HEARTBEAT", 0x50, 0x8B215014,   "add x20, x0, w1, uxtw #4 - haptics object: cached rows, 16 bytes each"),
    "HB_CAT":     ("HEARTBEAT", 0x58, 0xB8419102,   "ldur w2, [x8, #0x19]  - row: category"),
    "PAD_GET":    ("PAD_USER", 0x48, None,          "bl <singleton getter>: guard at +0xc (adrp/add), object at +0x1c (adrp/add)"),
    "TRIG_CALL":  ("PAD_USER", 0x9C, None,          "bl <shared empty function>: the platform's trigger effect call"),
    "PLAYER_PAD_LOOKUP":     ("PAD_USER", 0x50, None,          "bl <lookup>: ldr x8, [x0, #0x280]; ldr x0, [x8, x1, lsl #3]"),
    "DD_END":     ("LIST_APPEND", 0x34, 0xF942D419,    "ldr x25, [x0, #0x5a8]  - dropdown: items end (16-byte items)"),
    "DD_BEGIN":   ("LIST_APPEND", 0x38, 0xF942D01A,    "ldr x26, [x0, #0x5a0]  - dropdown: items begin"),
    "ML_LABELS":  ("MODE_LIST", 0x00, None,         "adrp/add: u32 label string id per input mode (0..4)"),
    "ML_IMG_VT":  ("MODE_LIST", 0x10, None,         "adrp/add (+0x10): image handle base vtable, stored before release"),
    "ML_ICONS":   ("MODE_LIST", 0x1C, None,         "adrp/add: {UTF-32 path, length} icon per input mode (0..4)"),
    "ML_MODE":    ("MODE_LIST", 0x34, 0x394002BC,   "ldrb w28, [x21]  - the input mode of this item"),
    "ML_LABEL_FN":("MODE_LIST", 0x50, None,         "bl <string by id>, result via x8"),
    "ML_ADD":     ("MODE_LIST", 0x60, 0xF942B908,   "ldr x8, [x8, #0x570]  - dropdown add item"),
    "ML_LOAD":    ("MODE_LIST", 0xC8, None,         "bl <image from path> (x0 path, x1 length, x2 0; result via x8)"),
    "ML_SET_ICON":("MODE_LIST", 0xD8, None,         "bl <set item icon> (dropdown, item, image *)"),
    "ML_RELEASE": ("MODE_LIST", 0xE8, None,         "bl <release image handle>"),
    "PC_NONE_MOV":("AREA_UI_CTOR", 0x244, 0x52800FA9, "mov w9, #0x7d         - the 'nothing selected' number (125)"),
    "PC_NONE_STR":("AREA_UI_CTOR", 0x248, 0xB9063269, "str w9, [x19, #0x630] - panel: selection number (breakpoint here)"),
    "PR_NONE_STR":("SELECTION_CLEAR", 0x0C, 0xB9063109, "str w9, [x8, #0x630]  - reset: selection number"),
    "PR_SEL_ADD": ("SELECTION_CLEAR", 0x10, 0x9118A109, "add x9, x8, #0x628    - reset: selection pointer, next to the number"),
}
DROPDOWN_SLOT_ADD, DROPDOWN_SLOT_SELECT = 174, 196

PADMGR_VTABLE = 0x104D48588          # controller manager vtable (reference build); slots 3..13 are the Mac stubs
PADMGR_FIRST, PADMGR_N = 3, 11


def macho(path):
    out = subprocess.run(["otool", "-l", path], capture_output=True, text=True, check=True).stdout
    m = re.search(r"sectname __text\s+segname __TEXT\s+addr (\S+)\s+size (\S+)\s+offset (\d+)", out)
    segs = {}
    for s in re.finditer(r"segname (\S+)\s+vmaddr (\S+)\s+vmsize (\S+)\s+fileoff (\d+)\s+filesize (\d+)", out):
        segs[s[1]] = (int(s[2], 16), int(s[3], 16), int(s[4]), int(s[5]))
    return int(m[1], 16), int(m[2], 16), int(m[3]), segs


def mask_for(words):
    masks = []
    adrp_regs = {}  # register -> index of the ADRP that set it
    n = len(words)
    for i, w in enumerate(words):
        mk = 0xFFFFFFFF
        if (w & 0x7C000000) == 0x14000000:                    # B / BL imm26
            imm = w & 0x3FFFFFF
            if imm & 0x2000000: imm -= 0x4000000
            if not (0 <= i + imm < n) or (w >> 31):           # leaves the run, or a call
                mk = 0xFC000000
        elif (w & 0x9F000000) == 0x90000000:                  # ADRP
            mk = 0x9F00001F
            adrp_regs[w & 31] = i
        elif (w & 0xFFC00000) == 0x91000000 and ((w >> 5) & 31) in adrp_regs:   # ADD Xd, Xn(adrp), #imm
            mk = 0xFFC003FF
        elif (w & 0x3B000000) == 0x39000000 and ((w >> 5) & 31) in adrp_regs:   # LDR/STR (unsigned imm) via ADRP
            mk = 0xFFC003FF
        masks.append(mk)
    return masks


def main():
    path = sys.argv[1]
    data = open(path, "rb").read()
    taddr, tsize, toff, segs = macho(path)
    text = data[toff:toff + tsize]

    def words_at(addr, n):
        o = toff + (addr - taddr)
        return [int.from_bytes(data[o + 4 * k:o + 4 * k + 4], "little") for k in range(n)]

    def count_matches(ws, ms):
        # anchor: the fully unmasked word that occurs least often
        best = None
        for k, (w, m) in enumerate(zip(ws, ms)):
            if m != 0xFFFFFFFF: continue
            c = text.count(w.to_bytes(4, "little"))
            if best is None or c < best[0]: best = (c, k)
        k = best[1]
        pat = ws[k].to_bytes(4, "little")
        hits, pos = [], text.find(pat)
        while pos != -1:
            if pos % 4 == 0 and pos >= 4 * k:
                st = pos - 4 * k
                if st + 4 * len(ws) <= len(text):
                    ok = all((int.from_bytes(text[st + 4 * j:st + 4 * j + 4], "little") & ms[j]) == (ws[j] & ms[j])
                             for j in range(len(ws)))
                    if ok: hits.append(taddr + st)
            pos = text.find(pat, pos + 1)
        return hits, k

    out = ["// Generated by tools/gen_sigs.py from the reference build. Do not edit.",
           "#pragma once", "#include <stdint.h>", "",
           "typedef struct { const char *name; uint64_t ref; uint32_t n, anchor; const uint32_t *w, *m; } codesig_t;", ""]
    names = []
    for name, addr, n, note in TARGETS:
        ws = words_at(addr, n)
        ms = mask_for(ws)
        for k, mk in EXTRA_MASKS.get(name, {}).items(): ms[k] &= mk
        hits, anchor = count_matches(ws, ms)
        if hits != [addr]:
            sys.exit(f"{name}: signature matches {[hex(h) for h in hits]}, expected only {addr:#x}")
        out.append(f"// {name}: {note}")
        out.append(f"static const uint32_t SIGW_{name}[{n}] = {{" + ",".join(f"0x{w:08X}" for w in ws) + "};")
        out.append(f"static const uint32_t SIGM_{name}[{n}] = {{" + ",".join(f"0x{m:08X}" for m in ms) + "};")
        names.append((name, addr, n, anchor))
        print(f"{name}: unique at {addr:#x} ({n} words, anchor {anchor})", file=sys.stderr)
    out.append("")
    out.append("enum { " + ", ".join(f"SIG_{n[0]}" for n in names) + ", SIG_COUNT };")
    out.append(f"#define SIG_FIRST_OPTIONAL SIG_{OPTIONAL_FROM}  // from here on: optional features (rumble, options item)")
    out.append(f"#define DROPDOWN_SLOT_ADD {DROPDOWN_SLOT_ADD}")
    out.append(f"#define DROPDOWN_SLOT_SELECT {DROPDOWN_SLOT_SELECT}")
    out.append("static const codesig_t SIGS[SIG_COUNT] = {")
    for name, addr, n, anchor in names:
        out.append(f'    {{"{name}", 0x{addr:X}ULL, {n}, {anchor}, SIGW_{name}, SIGM_{name}}},')
    out.append("};")
    out.append("")
    # Sites: verify the expected word is present and unmasked in the signature
    for site, (sym, off, word, note) in SITES.items():
        addr = dict((t[0], t[1]) for t in TARGETS)[sym]
        actual = words_at(addr + off, 1)[0]
        if word is not None and actual != word:
            sys.exit(f"{site}: expected {word:#010x} at {sym}+{off:#x}, found {actual:#010x}")
        out.append(f"// {site}: {note}")
        out.append(f"#define SITE_{site}_SIG SIG_{sym}")
        out.append(f"#define SITE_{site}_OFF 0x{off:X}")
        if word is not None: out.append(f"#define SITE_{site}_WORD 0x{word:08X}u")
    out.append("")
    # Manager stubs: the code of slots 3..12, as found in the reference build
    dc = segs["__DATA_CONST"]
    stubs = []
    for k in range(PADMGR_N):
        o = dc[2] + (PADMGR_VTABLE + 8 * (PADMGR_FIRST + k) - dc[0])
        raw = int.from_bytes(data[o:o + 8], "little")
        tgt = 0x100000000 + (raw & 0xFFFFFFFFF)               # DYLD_CHAINED_PTR_64_OFFSET rebase
        code = []
        for w in words_at(tgt, 4):
            code.append(w)
            if w == 0xD65F03C0: break                          # ret
        stubs.append((tgt, code))
    out.append("// Controller manager: the 11 Mac stubs in vtable slots 3..13 (each a few words ending in ret).")
    out.append(f"#define PADMGR_VTABLE_REF 0x{PADMGR_VTABLE:X}ULL")
    out.append(f"#define PADMGR_FIRST_SLOT {PADMGR_FIRST}")
    out.append(f"#define PADMGR_NSLOTS {PADMGR_N}")
    out.append("typedef struct { uint64_t ref; uint32_t n; uint32_t w[4]; } placeholder_t;")
    out.append("static const placeholder_t PADMGR_PLACEHOLDERS[PADMGR_NSLOTS] = {")
    for tgt, code in stubs:
        out.append(f"    {{0x{tgt:X}ULL, {len(code)}, {{" + ",".join(f"0x{w:08X}" for w in code) + "}},")
    out.append("};")
    print("\n".join(out))


if __name__ == "__main__":
    main()
