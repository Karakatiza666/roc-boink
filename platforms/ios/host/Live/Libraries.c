/* The tables of the static libraries that this app is linked with, for boink_engine_host (GameParts.swift).
 * scripts/ios.sh link compiles this file for each app: BOINK_MEDIA and BOINK_GPU by what its archive uses. */
#ifdef BOINK_MEDIA
extern const char boink_media_api;
const void *const boink_host_media_api = &boink_media_api;
#else
const void *const boink_host_media_api = 0;
#endif

#ifdef BOINK_GPU
extern const char boink_gpu_api;
const void *const boink_host_gpu_api = &boink_gpu_api;
#else
const void *const boink_host_gpu_api = 0;
#endif
