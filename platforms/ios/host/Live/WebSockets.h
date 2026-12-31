#include <stddef.h>
#include <stdint.h>

/* The connections of `pf.WebSocket`. scripts/ios.sh link compiles WebSockets.m only into an app that opens one. */
struct boink_web_sockets {
	/* Once, before the start of the engine. `event`: what happens to a connection, on the main thread and never inside of an entry. */
	void (*listen)(void (*event)(uint32_t id, uint32_t what, uint64_t num, const uint8_t *bytes, size_t len));
	/* `boink_engine_socket`, for `event`. The host cannot name it, because each app has the host. */
	void (*heard)(uint32_t id, uint32_t what, uint64_t num, const uint8_t *bytes, size_t len);
};

/* NULL in an app that opens none (Libraries.c). */
extern const struct boink_web_sockets *const boink_host_web_sockets;
