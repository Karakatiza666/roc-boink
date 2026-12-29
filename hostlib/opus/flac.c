// The FLAC decoder behind source.zig: dr_flac (public domain or MIT-0), from the same source as dr_wav.
#include <stdlib.h>

#define DR_FLAC_IMPLEMENTATION
#define DR_FLAC_NO_STDIO
#define DR_FLAC_NO_SIMD
#include "dr_flac.h"

// NULL when the file is not right, or when there is no memory. The caller frees the samples.
short *boink_flac_read(const void *bytes, size_t len, unsigned *channels, unsigned *rate, unsigned long long *frames) {
    return drflac_open_memory_and_read_pcm_frames_s16(bytes, len, channels, rate, frames, NULL);
}

void boink_flac_free(short *samples) {
    drflac_free(samples, NULL);
}
