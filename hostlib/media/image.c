// stb_image (MIT or public domain) behind image.zig, for PNG and JPEG. PACKS-LICENSES.md has its version and
// text. image.zig checks the size of a picture first, so the limits here are a second line only.
#include <stdlib.h>
#include <string.h>

// More than the largest picture of image.zig needs. A file cannot ask for more memory at once.
#define LARGEST ((size_t)600 << 20)
static void *take(size_t n) { return n > LARGEST ? NULL : malloc(n); }
static void *grow(void *p, size_t n) { return n > LARGEST ? NULL : realloc(p, n); }

#define STBI_MALLOC(n) take(n)
#define STBI_REALLOC(p, n) grow(p, n)
#define STBI_FREE(p) free(p)
#define STB_IMAGE_STATIC
#define STB_IMAGE_IMPLEMENTATION
#define STBI_ONLY_PNG
#define STBI_ONLY_JPEG
#define STBI_NO_STDIO
#define STBI_NO_LINEAR
#define STBI_NO_HDR
#define STBI_NO_FAILURE_STRINGS
#define STBI_NO_THREAD_LOCALS
#define STBI_MAX_DIMENSIONS 16384
#define STBI_ASSERT(x) ((void)(x))
#include "stb_image.h"

// The picture as rows of RGBA with straight alpha, for `boink_image_free`. NULL: the file is broken, or there is
// no memory.
unsigned char *boink_image_decode(const unsigned char *bytes, int len, int *width, int *height) {
    int channels;
    return stbi_load_from_memory(bytes, len, width, height, &channels, 4);
}

#ifdef BOINK_IMAGE_GREY16
// The picture as rows of grey with 16 bits, for `boink_image_free`. image.zig checks first
// that the file has 16 bits.
unsigned short *boink_image_decode_grey16(const unsigned char *bytes, int len, int *width, int *height) {
    int channels;
    return stbi_load_16_from_memory(bytes, len, width, height, &channels, 1);
}
#endif

void boink_image_free(void *p) { free(p); }
