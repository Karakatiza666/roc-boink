// Makes the sound files of this folder: sines at half of full scale, 440 Hz on the left (or only)
// side and 660 Hz on the right. They hold whole waves, so each file loops without a jump.
//
//   tone.ogg    44,100 Hz, 2 channels, 0.4 s   libvorbis quality 0.4
//   long.ogg    22,050 Hz, 1 channel, 12 s     libvorbis quality 0
//   tone.mp3    48,000 Hz, 2 channels, 0.4 s   LAME 128 kbit/s, with its tag
//   low.mp3     22,050 Hz, 1 channel, 0.4 s    LAME 64 kbit/s (MPEG 2), with its tag
//
// Not part of a build. It was linked with libogg 06a5e026, libvorbis 1b75110b and LAME 3.100, and run
// in this folder. No code of these encoders is in the files or in this repository.
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vorbis/vorbisenc.h>
#include "lame.h"

static float wave(long i, long rate, int side) {
    return 0.5f * (float)sin(2 * 3.14159265358979323846 * (side ? 660 : 440) * i / rate);
}

static void pages(ogg_stream_state *o, FILE *f, int flush) {
    ogg_page g;
    while (flush ? ogg_stream_flush(o, &g) : ogg_stream_pageout(o, &g)) {
        fwrite(g.header, 1, g.header_len, f);
        fwrite(g.body, 1, g.body_len, f);
    }
}

static void ogg(const char *name, long rate, int channels, long n, float quality) {
    FILE *f = fopen(name, "wb");
    vorbis_info vi;
    vorbis_comment vc;
    vorbis_dsp_state vd;
    vorbis_block vb;
    ogg_stream_state o;
    ogg_packet p[3];
    vorbis_info_init(&vi);
    if (vorbis_encode_init_vbr(&vi, channels, rate, quality)) exit(1);
    vorbis_comment_init(&vc);
    vorbis_analysis_init(&vd, &vi);
    vorbis_block_init(&vd, &vb);
    ogg_stream_init(&o, 1);
    vorbis_analysis_headerout(&vd, &vc, &p[0], &p[1], &p[2]);
    for (int i = 0; i < 3; i++) {
        ogg_stream_packetin(&o, &p[i]);
        if (i != 1) pages(&o, f, 1);
    }
    for (long at = 0; at <= n;) {
        long part = n - at < 1024 ? n - at : 1024;
        float **b = vorbis_analysis_buffer(&vd, 1024);
        for (long i = 0; i < part; i++)
            for (int c = 0; c < channels; c++) b[c][i] = wave(at + i, rate, c);
        vorbis_analysis_wrote(&vd, part);
        at += part;
        while (vorbis_analysis_blockout(&vd, &vb) == 1) {
            vorbis_analysis(&vb, NULL);
            vorbis_bitrate_addblock(&vb);
            while (vorbis_bitrate_flushpacket(&vd, &p[0])) {
                ogg_stream_packetin(&o, &p[0]);
                pages(&o, f, p[0].e_o_s);
            }
        }
        if (part == 0) break;
    }
    fclose(f);
}

static void mp3(const char *name, int rate, int channels, int n, int kbits) {
    FILE *f = fopen(name, "wb+");
    lame_global_flags *g = lame_init();
    float *l = malloc(n * sizeof *l), *r = malloc(n * sizeof *r);
    unsigned char *out = malloc(1 << 20);
    for (int i = 0; i < n; i++) l[i] = wave(i, rate, 0), r[i] = wave(i, rate, 1);
    lame_set_in_samplerate(g, rate);
    lame_set_out_samplerate(g, rate);
    lame_set_num_channels(g, channels);
    lame_set_mode(g, channels == 1 ? MONO : STEREO);
    lame_set_brate(g, kbits);
    lame_set_bWriteVbrTag(g, 1);
    if (lame_init_params(g) < 0) exit(1);
    fwrite(out, 1, lame_encode_buffer_ieee_float(g, l, r, n, out, 1 << 20), f);
    fwrite(out, 1, lame_encode_flush(g, out, 1 << 20), f);
    size_t tag = lame_get_lametag_frame(g, out, 1 << 20);
    fseek(f, 0, SEEK_SET);
    fwrite(out, 1, tag, f);
    fclose(f);
}

int main(void) {
    ogg("tone.ogg", 44100, 2, 17640, 0.4f);
    ogg("long.ogg", 22050, 1, 264600, 0.0f);
    mp3("tone.mp3", 48000, 2, 19200, 128);
    mp3("low.mp3", 22050, 1, 8820, 64);
    return 0;
}
