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

/* ns the convention check (BOINK_START_CHECK) took in the last entry: a benchmark's engine
 * time leaves it out. */
uint64_t boink_engine_test_check_ns(void);

/* The task trace since the last call (lines `  @MS tN ...`), valid until the next entry. */
const uint8_t *boink_engine_test_trace(size_t *len);

/* Live tasks. */
uint32_t boink_engine_test_tasks(void);

/* Simulated HTTP (the spec steps stub-http, stub-http-reject, run-effect and
 * expect-pending-effects; tasks.zig). `on` 1: every request waits in the simulation and never
 * reaches boink_host_http_start; 0 (the default): real requests. */
void boink_engine_test_http_sim(uint32_t on);
/* stub-http: label, url, status, headers ("name\tvalue\n" lines), body. */
void boink_engine_test_stub_http(const uint8_t *label, size_t label_len, const uint8_t *url, size_t url_len,
                                 uint32_t status, const uint8_t *head, size_t head_len,
                                 const uint8_t *body, size_t body_len);
/* stub-http-reject: label, kind (1 network, 2 timeout), detail. */
void boink_engine_test_stub_reject(const uint8_t *label, size_t label_len, uint32_t kind,
                                   const uint8_t *detail, size_t detail_len);
/* run-effect N (one-based): "" (`*len` 0) when the request ran, else the reason; valid until
 * the next call. It is an engine entry: read the ops after it. */
const uint8_t *boink_engine_test_run_effect(uint64_t n, size_t *len);
/* expect-pending-effects: the requests waiting for run-effect. */
uint32_t boink_engine_test_pending_effects(void);

/* Workers (M18, workers.zig). worker-pool N: at most N worker threads (before the first job). */
void boink_engine_test_worker_pool(uint32_t n);
/* expect-workers: `out[10]` gets limit, live, running, queued, started, answered, lost,
 * stopped, timed out, dropped. */
void boink_engine_test_workers(uint64_t *out);
/* await-work: a test build never calls boink_host_work_wake; this waits (real time, at most
 * `ms`) for a worker's reply. 1: one is waiting (call boink_engine_work_done as a turn, then
 * again); 0: no job in flight; 2: none came in time. */
uint32_t boink_engine_test_work_wait(uint64_t ms);

#ifdef __cplusplus
}
#endif

#endif
