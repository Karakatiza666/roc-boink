/* The tables of the static libraries that this app is linked with, for boink_engine_host (GameParts.swift).
 * scripts/ios.sh link compiles this file for each app: BOINK_MEDIA, BOINK_AUDIO, BOINK_SOCKETS and BOINK_GPU by what its archive uses. */
#ifdef BOINK_MEDIA
extern const char boink_media_api;
const void *const boink_host_media_api = &boink_media_api;
#else
const void *const boink_host_media_api = 0;
#endif

#ifndef BOINK_AUDIO
/* With it: AudioSession.m. */
const void *const boink_host_audio_session = 0;
#endif

#ifndef BOINK_SOCKETS
/* With it: WebSockets.m. */
const void *const boink_host_web_sockets = 0;
#endif

#ifdef BOINK_GPU
extern const char boink_gpu_api;
const void *const boink_host_gpu_api = &boink_gpu_api;
#else
const void *const boink_host_gpu_api = 0;
#endif
