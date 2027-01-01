// The C decoders behind decode.zig, in one file: stb_vorbis (MIT or public domain), dr_mp3 and dr_wav
// (public domain or MIT-0). AUDIO-LICENSES.md has their versions and texts. The build puts their folders on
// the include path. The structs of dr_mp3 and dr_wav stay on this side, so decode.zig needs no layout.
#include <stdlib.h>

#define STB_VORBIS_NO_STDIO
#define STB_VORBIS_NO_PUSHDATA_API
#define STB_VORBIS_NO_COMMENTS
#define STB_VORBIS_MAX_CHANNELS 2
#include "stb_vorbis.c"

#define DR_MP3_IMPLEMENTATION
#define DR_MP3_NO_STDIO
#define DR_MP3_ONLY_MP3
#include "dr_mp3.h"

#define DR_WAV_IMPLEMENTATION
#define DR_WAV_NO_STDIO
#include "dr_wav.h"

// Each `open` gives NULL for a file that is not right, or when there is no memory.

stb_vorbis *boink_ogg_open(const unsigned char *bytes, int len, int *error, unsigned *rate, unsigned *channels) {
    stb_vorbis *v = stb_vorbis_open_memory(bytes, len, error, NULL);
    if (!v) return NULL;
    stb_vorbis_info info = stb_vorbis_get_info(v);
    *rate = info.sample_rate;
    *channels = (unsigned)info.channels;
    return v;
}

drmp3 *boink_mp3_open(const void *bytes, size_t len) {
    drmp3 *d = malloc(sizeof *d);
    if (d && !drmp3_init_memory(d, bytes, len, NULL)) {
        free(d);
        return NULL;
    }
    return d;
}

// The frames that the encoder added at the start and at the end.
void boink_mp3_trim(const drmp3 *d, unsigned *start, unsigned *end) {
    *start = d->delayInPCMFrames;
    *end = d->paddingInPCMFrames;
}

void boink_mp3_close(drmp3 *d) {
    drmp3_uninit(d);
    free(d);
}

drwav *boink_wav_open(const void *bytes, size_t len, unsigned *rate, unsigned *channels, unsigned long long *frames) {
    drwav *d = malloc(sizeof *d);
    if (d && !drwav_init_memory(d, bytes, len, NULL)) {
        free(d);
        return NULL;
    }
    if (d) {
        *rate = d->sampleRate;
        *channels = d->channels;
        *frames = d->totalPCMFrameCount;
    }
    return d;
}

void boink_wav_close(drwav *d) {
    drwav_uninit(d);
    free(d);
}
