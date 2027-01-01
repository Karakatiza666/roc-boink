/* The C entries of the live iOS app: the engine (boink_engine.h) and the animation spec parser (boink_anim.h).
 * scripts/ios.sh live-host gives it to swiftc as the bridging header; the include paths come from -Xcc -I. */
#include "boink_engine.h"
#include "boink_anim.h"
#include "AudioSession.h"
#include "WebSockets.h"

/* Libraries.c: the tables of libboink_media.a and libboink_gpu.a, NULL without the library. */
extern const void *const boink_host_media_api;
extern const void *const boink_host_gpu_api;
