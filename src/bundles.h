// Reads files from the game's own data (Bundles2), inside the game, with the game's own Oodle decompressor.
//
// Format (as documented by the community, https://github.com/poe-tool-dev/ggpk.discussion/wiki/Bundle-scheme):
//  - A bundle file (Bundles2/<name>.bundle.bin): a 60-byte header (decompressed size u64 at +20, chunk count u32 at
//    +36, chunk size u32 at +40), the compressed size of each chunk (u32), then the chunks. Every chunk decompresses to
//    the chunk size, except the last.
//  - The index (Bundles2/_.index.bin) is a bundle. Decompressed: the bundle count, each bundle's name length, name and
//    size; the file count, each file's path hash (u64), bundle number, offset and size in the decompressed bundle; then
//    the folder tables, which aren't needed.
//  - A file's path hash: MurmurHash64A of its lowercase path, seed 0x1337b33f.
// Only the chunks that hold the wanted bytes are read and decompressed.
#pragma once
#include <stddef.h>
#include <stdint.h>

// OodleLZ_Decompress and OodleLZDecoder_MemorySizeNeeded, as the game calls them.
typedef intptr_t (*gb_decompress_fn)(const void *comp, intptr_t comp_len, void *raw, intptr_t raw_len, int fuzz_safe,
                                     int check_crc, int verbosity, void *dict_base, intptr_t dict_size, void *callback,
                                     void *callback_data, void *decoder_memory, intptr_t decoder_memory_size,
                                     int thread_phase);
typedef intptr_t (*gb_memsize_fn)(int compressor, intptr_t raw_len);

typedef struct gb gb_t;

// Opens the game's data in <game folder>/Bundles2 and reads the index's file table. NULL on failure, with the reason.
gb_t *gb_open(const char *game_dir, gb_decompress_fn decompress, gb_memsize_fn memsize, char *why, size_t why_len);
// A file by its path (as the game names it, any case): malloc'd bytes and their count, or NULL.
uint8_t *gb_read(gb_t *g, const char *path, size_t *size);
size_t gb_files(const gb_t *g);  // files in the index
void gb_close(gb_t *g);

uint64_t gb_hash(const char *path);  // the index's path hash
