/* The C entries of the live iOS app: the engine (boink_engine.h) and the animation spec parser (boink_anim.h).
 * scripts/ios.sh live-host gives it to swiftc as the bridging header; the include paths come from -Xcc -I. */
#include "boink_engine.h"
#include "boink_anim.h"
