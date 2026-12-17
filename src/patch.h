// Writing pointers into the game's read-only data (vtables). Code pages stay untouched: under the hardened runtime
// they can't be written, and data pages only need a short PROT_READ | PROT_WRITE window.
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <sys/mman.h>
#include <unistd.h>

// Copies n words to dst, opening the pages they span for writing and closing them again. False if the pages could
// not be opened (nothing written then).
static inline bool patch_words(uint64_t *dst, const uint64_t *src, int n) {
    const uintptr_t page = (uintptr_t)getpagesize();
    const uintptr_t first = (uintptr_t)dst / page * page;
    const uintptr_t last = ((uintptr_t)(dst + n) + page - 1) / page * page;
    if (mprotect((void *)first, last - first, PROT_READ | PROT_WRITE) != 0) return false;
    for (int i = 0; i < n; i++) dst[i] = src[i];
    mprotect((void *)first, last - first, PROT_READ);
    return true;
}
