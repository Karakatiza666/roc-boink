/*
 * boink_engine_test.h: the test entries of libboink_engine.a. Only the test variant of the
 * library has them (zig build macos-engine -Dmacos-test-entries: test_root.zig); the Swift
 * host's step mode (platforms/macos/host/test/, swiftc -D BOINK_TEST) imports this header as
 * the module BoinkEngineTest of module.modulemap. The release library and host have none.
 */
#ifndef BOINK_ENGINE_TEST_H
#define BOINK_ENGINE_TEST_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* The hole calls of the engine's last mount or refresh. */
uint32_t boink_engine_test_calls(void);

#ifdef __cplusplus
}
#endif

#endif
