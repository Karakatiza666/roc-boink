// The static libboink_audio (Android, iOS) has this null when the app was linked without libboink_opus, which has
// the strong symbol of this name (hostlib/opus/export.zig).
__attribute__((weak, visibility("hidden"))) const void *const volatile boink_opus_api = 0;
