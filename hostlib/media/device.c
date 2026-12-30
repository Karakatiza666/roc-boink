// The sound device of Linux, Windows and Android for device.zig: miniaudio (public domain or MIT-0),
// without its mixer and its decoders. AUDIO-LICENSES.md has its version and text.
#include <stdlib.h>
#ifndef _WIN32
#include <dlfcn.h>
// The sound libraries of the system stay loaded. libaaudio of Android has destructors for the threads
// that used it, and a thread that ends after the library is gone would jump into nothing.
#define dlclose(library) ((void)(library), 0)
#endif

#define MA_API static
#define MA_NO_DECODING
#define MA_NO_ENCODING
#define MA_NO_GENERATION
#define MA_NO_RESOURCE_MANAGER
#define MA_NO_NODE_GRAPH
#define MA_NO_ENGINE
#define MA_ENABLE_ONLY_SPECIFIC_BACKENDS
#define MA_ENABLE_WASAPI
#define MA_ENABLE_PULSEAUDIO
#define MA_ENABLE_ALSA
#define MA_ENABLE_AAUDIO
#define MINIAUDIO_IMPLEMENTATION
#include "miniaudio.h"

#if defined(__linux__) && !defined(__ANDROID__)
// Without a sound card, libasound writes ten lines to stderr for each try to open one.
static void quiet_alsa(const char *file, int line, const char *function, int error, const char *text, ...) {
    (void)file, (void)line, (void)function, (void)error, (void)text;
}

static void silence_alsa(void) {
    static void *library;
    if (!library && (library = dlopen("libasound.so.2", RTLD_NOW))) {
        int (*set)(void (*)(const char *, int, const char *, int, const char *, ...)) = dlsym(library, "snd_lib_error_set_handler");
        if (set) set(quiet_alsa);
    }
}
#else
static void silence_alsa(void) {}
#endif

typedef void (*boink_render)(void *ctx, float *out, ma_uint32 frames);

typedef struct {
    ma_context context;
    ma_device device;
    boink_render render;
    void *ctx;
    // 1 while the host wants sound. A stop in that time is a lost device.
    ma_atomic_bool32 wanted;
    ma_atomic_bool32 lost;
} boink_sound;

static void on_data(ma_device *device, void *out, const void *in, ma_uint32 frames) {
    boink_sound *s = device->pUserData;
    (void)in;
    s->render(s->ctx, out, frames);
}

static void on_notice(const ma_device_notification *n) {
    boink_sound *s = n->pDevice->pUserData;
    if (n->type == ma_device_notification_type_stopped && ma_atomic_bool32_get(&s->wanted)) ma_atomic_bool32_set(&s->lost, MA_TRUE);
}

void boink_sound_close(boink_sound *s) {
    ma_atomic_bool32_set(&s->wanted, MA_FALSE);
    ma_device_uninit(&s->device);
    ma_context_uninit(&s->context);
    free(s);
}

// The default device with two channels of 32-bit floats at `rate`, stopped. miniaudio converts to the
// format of the device, and follows a change of the default device. NULL: there is no device.
boink_sound *boink_sound_open(boink_render render, void *ctx, unsigned rate) {
    boink_sound *s = calloc(1, sizeof *s);
    if (!s) return NULL;
    silence_alsa();
    s->render = render;
    s->ctx = ctx;
    ma_context_config context = ma_context_config_init();
    context.threadPriority = ma_thread_priority_realtime;
    if (ma_context_init(NULL, 0, &context, &s->context) != MA_SUCCESS) {
        free(s);
        return NULL;
    }
    ma_device_config c = ma_device_config_init(ma_device_type_playback);
    c.playback.format = ma_format_f32;
    c.playback.channels = 2;
    c.sampleRate = rate;
    c.periodSizeInMilliseconds = 10;
    c.dataCallback = on_data;
    c.notificationCallback = on_notice;
    c.pUserData = s;
    c.noPreSilencedOutputBuffer = MA_TRUE;
    c.noClip = MA_TRUE;
    c.noFixedSizedCallback = MA_TRUE;
    c.aaudio.usage = ma_aaudio_usage_game;
    c.aaudio.contentType = ma_aaudio_content_type_sonification;
    if (ma_device_init(&s->context, &c, &s->device) != MA_SUCCESS) {
        ma_context_uninit(&s->context);
        free(s);
        return NULL;
    }
    return s;
}

int boink_sound_start(boink_sound *s) {
    ma_atomic_bool32_set(&s->wanted, MA_TRUE);
    return ma_device_start(&s->device) == MA_SUCCESS;
}

void boink_sound_stop(boink_sound *s) {
    ma_atomic_bool32_set(&s->wanted, MA_FALSE);
    ma_device_stop(&s->device);
}

int boink_sound_lost(boink_sound *s) { return ma_atomic_bool32_get(&s->lost); }

// The time from the render to the speaker, as far as the device tells.
unsigned long long boink_sound_latency_ns(boink_sound *s) {
    unsigned long long frames = (unsigned long long)s->device.playback.internalPeriodSizeInFrames * s->device.playback.internalPeriods;
    return s->device.playback.internalSampleRate ? frames * 1000000000ull / s->device.playback.internalSampleRate : 0;
}

const char *boink_sound_name(boink_sound *s) { return ma_get_backend_name(s->context.backend); }
