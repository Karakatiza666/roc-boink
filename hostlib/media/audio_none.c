// The static libboink_media (Android, iOS) has this null when the app was linked without libboink_audio, which has the
// strong symbol of this name (audio_export.zig).
__attribute__((weak, visibility("hidden"))) const void *const volatile boink_audio_api = 0;
