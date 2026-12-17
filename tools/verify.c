// Offline check: resolves every target against the game executable on disk, the way the library does at load.
// usage: build/verify "<path to 'Path of Exile 2' executable>"
#include <fcntl.h>
#include <mach-o/loader.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include "../src/resolver.h"

// File cells hold DYLD_CHAINED_PTR_64_OFFSET fixups: a rebase's low 36 bits are the target offset from the image base.
static uint64_t file_ptr(const void *img, const uint8_t *cell) {
    const image_t *im = img;
    uint64_t raw;
    memcpy(&raw, cell, 8);
    if (raw >> 63) return 0;  // bind
    uint64_t tgt = 0x100000000ULL + (raw & 0xFFFFFFFFFULL);
    return tgt >= im->text_vm && tgt < im->text_vm + im->text_size ? tgt : 0;
}

// Finds a segment by name in a mapped executable file's load commands.
static const struct segment_command_64 *segment_named(const struct mach_header_64 *mh, const char *name) {
    const uint8_t *cmd = (const uint8_t *)(mh + 1), *end = cmd + mh->sizeofcmds;
    while (cmd < end) {
        const struct segment_command_64 *seg = (const struct segment_command_64 *)cmd;
        if (seg->cmd == LC_SEGMENT_64 && strncmp(seg->segname, name, sizeof seg->segname) == 0) return seg;
        cmd += seg->cmdsize;
    }
    return NULL;
}

// The code section and data segments of a mapped executable file.
static bool read_layout(const uint8_t *file, image_t *im) {
    const struct mach_header_64 *mh = (const struct mach_header_64 *)file;
    if (mh->magic != MH_MAGIC_64) return false;
    const struct segment_command_64 *text_seg = segment_named(mh, "__TEXT");
    if (!text_seg) return false;
    const struct section_64 *sections = (const struct section_64 *)(text_seg + 1);
    for (uint32_t k = 0; k < text_seg->nsects && !im->text; k++) {
        if (strncmp(sections[k].sectname, "__text", sizeof sections[k].sectname) != 0) continue;
        im->text = file + sections[k].offset;
        im->text_vm = sections[k].addr;
        im->text_size = sections[k].size;
    }
    static const char *const data_segments[] = {"__DATA_CONST", "__DATA"};
    for (int k = 0; k < 2; k++) {
        const struct segment_command_64 *seg = segment_named(mh, data_segments[k]);
        if (seg && im->ndata < 4) im->data[im->ndata++] = (typeof(im->data[0])){file + seg->fileoff, seg->vmaddr, seg->filesize};
    }
    return im->text && im->ndata > 0;
}

int main(int argc, char **argv) {
    if (argc != 2) { fprintf(stderr, "usage: verify <path to the game executable>\n"); return 2; }
    const int fd = open(argv[1], O_RDONLY);
    struct stat info;
    if (fd < 0 || fstat(fd, &info) != 0) { perror(argv[1]); return 2; }
    const uint8_t *file = mmap(NULL, (size_t)info.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    image_t im = {.ptr_at = file_ptr};
    if (file == MAP_FAILED || !read_layout(file, &im)) { fprintf(stderr, "not a thin 64-bit Mach-O executable\n"); return 2; }
    targets_t t;
    bool ok = resolve_targets(&im, &t);
    for (int s = 0; s < SIG_COUNT; s++)
        printf("%-10s %#llx %s\n", SIGS[s].name, (unsigned long long)t.fn[s], t.fn[s] == SIGS[s].ref ? "(= reference)" : t.fn[s] ? "(moved)" : "NOT FOUND");
    printf("parser bp  %#llx\nparser ret %#llx\nmode byte  %#llx\nmanager vt %#llx (%d candidate%s)\n",
           (unsigned long long)t.parser_bp, (unsigned long long)t.parser_ret, (unsigned long long)t.mode_byte,
           (unsigned long long)t.mgr_vt, t.mgr_candidates, t.mgr_candidates == 1 ? "" : "s");
    if (ok) {
        if (t.haptics)
            printf("rumble     player tick %#llx, assignment singleton %#llx (guard %#llx)\n", (unsigned long long)t.player_tick,
                   (unsigned long long)t.pad_obj, (unsigned long long)t.pad_guard);
        else
            printf("rumble     UNAVAILABLE: %s (controllers still work)\n", t.haptics_error);
        printf("triggers   %s\n", t.trigger_call ? "probe site found (call to the empty platform function)" : "probe site not found (probe off)");
        if (t.options) {
            printf("options    add item %#llx, label table %#llx, icon table %#llx, set icon %#llx, %d dropdown vtables:",
                   (unsigned long long)t.list_append, (unsigned long long)t.label_table, (unsigned long long)t.icon_table,
                   (unsigned long long)t.set_icon_fn, t.ndropdown);
            for (int k = 0; k < t.ndropdown; k++) printf(" %#llx", (unsigned long long)(t.dropdown_slot[k] - 8 * DROPDOWN_SLOT_ADD));
            printf("\n");
        } else
            printf("options    UNAVAILABLE: %s (no \"Controller\" item; controllers still work)\n", t.options_error);
        if (t.panel_bp) printf("panel fix  breakpoint %#llx (constructor's store of \"nothing selected\")\n", (unsigned long long)t.panel_bp);
        else printf("panel fix  UNAVAILABLE: %s (opening the inventory may crash)\n", t.panel_error);
    }
    printf("%s%s\n", ok ? (t.haptics && t.options ? "OK: all targets resolved" : "OK: controller targets resolved, some optional features off") : "FAILED: ", ok ? "" : t.error);
    return ok ? 0 : 1;
}
