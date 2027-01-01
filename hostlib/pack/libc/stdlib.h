// What hostlib/media/image.c needs of a C library, for the plugin runner, which has none.
// The functions are in hostlib/pack/heap.zig.
#pragma once
#include <stddef.h>
void *boink_pack_malloc(size_t n);
void *boink_pack_realloc(void *p, size_t n);
void boink_pack_free(void *p);
#define malloc boink_pack_malloc
#define realloc boink_pack_realloc
#define free boink_pack_free
static inline int abs(int x) { return x < 0 ? -x : x; }
