// The static libboink_media (Android, iOS) has this null when the app was linked without libboink_packs, which has the
// strong symbol of this name (packs_export.zig).
__attribute__((weak, visibility("hidden"))) const void *const volatile boink_packs_api = 0;
