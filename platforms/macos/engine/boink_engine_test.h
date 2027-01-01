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

/* The region fixtures of a test build (svc_region.zig): `host-event "region" ID` picks `en_US`
 * (the start), `de_DE` or `ja_JP`; false for another ID. */
_Bool boink_engine_test_region(const uint8_t *id, size_t len);
/* The wire of the region now, for `<boink:region>`. */
const uint8_t *boink_engine_test_region_wire(size_t *len);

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
/* `host expect fork-copies N` (which 0), `host expect job-copies N` (which 1): lists that the
   job glue copied because they were not unique (hostlib/jobs `fork_copies`, `job_copies`).
   `host expect job-heaps N` (2), `host expect job-heap-bytes N` (3): the heaps of jobs and
   services that live, and the bytes they hold (hostlib/jobs/heap.zig). */
uint64_t boink_engine_test_copies(uint32_t which);
/* expect-workers: `out[10]` gets limit, live, running, queued, started, answered, lost,
 * stopped, timed out, dropped. */
void boink_engine_test_workers(uint64_t *out);
/* await-work: a test build never calls boink_host_work_wake; this waits (real time, at most
 * `ms`) for a worker's reply. 1: one is waiting (call boink_engine_work_done as a turn, then
 * again); 0: no job in flight; 2: none came in time. */
uint32_t boink_engine_test_work_wait(uint64_t ms);
/* await-frame: waits (real time, at most `ms`) for a wake of the GPU thread. 1: it came (call
 * boink_engine_work_done as a turn); 2: none came in time. */
uint32_t boink_engine_test_frame_wait(uint64_t ms);
/* The arrival turns run so far: await-frame delivers wakes until this grows. */
uint64_t boink_engine_test_frame_arrivals(void);
/* A tape of core `Tape` (hostlib/tape), before boink_engine_start, which takes the flags of the tape.
 * 0: not a whole tape of this contract. With a tape, a display refresh and an arrival run no turn. */
uint32_t boink_engine_test_tape(const uint8_t *bytes, size_t len);
/* A step of the replay: the next turn when it is time for it, then the answers of the tape and the
 * tasks. It is an engine entry: read the ops after it. Returns how many records are done. */
uint64_t boink_engine_test_tape_step(void);
/* Why the replay is not the recording with `turns` turns ("": it is), valid until the end. */
const uint8_t *boink_engine_test_tape_why(uint64_t turns, size_t *len);
/* `picture`: the last picture of the surface `name`, which has no layer, as a PPM file at `path`.
 * W << 32 | H, or 0 when there is none in 30 s. `colours`: how many it has with 4 bits for each channel. */
uint64_t boink_engine_test_picture(const uint8_t *name, size_t name_len, const char *path, uint32_t *colours);

/* Storage and picked files (M11, M13; store.zig). `on` 1: a save is recorded under its
 * suggested name (and written to BOINK_SAVE_DIR) and answered at once, with no
 * boink_host_save. */
void boink_engine_test_files_sim(uint32_t on);
/* files, drop: a file of the spec's setup (name, media type, contents) gets a handle; 0 when
 * the engine keeps 64 already. */
uint32_t boink_engine_test_file_add(const uint8_t *name, size_t name_len, const uint8_t *mime, size_t mime_len,
                                    const uint8_t *bytes, size_t bytes_len);
/* The surface source `audio.level` of a test run: a fixed value while an audio capture of the
 * engine's stub is open, else 0. */
float boink_engine_test_audio_level(void);
/* host-event drag-out: the name of the handle `id`, or NULL; valid until the handle goes. */
const uint8_t *boink_engine_test_file_name(uint32_t id, size_t *len);
/* expect-storage: the value of `key` in the local store, or NULL; valid until the next change. */
const uint8_t *boink_engine_test_storage_get(const uint8_t *key, size_t key_len, size_t *len);
/* expect-saved: the bytes of the last save to `name`, or NULL. */
const uint8_t *boink_engine_test_saved(const uint8_t *name, size_t name_len, size_t *len);

/* The test host's answers and request log (spec_host.zig; the steps host-answer and
 * expect-host). A held answer (`hold` 1) waits until its task is canceled. */
void boink_engine_test_host_answer(const uint8_t *name, size_t name_len, uint16_t status,
                                   const uint8_t *text, size_t text_len, uint32_t hold);
/* A request that a service of the Swift host made. */
void boink_engine_test_host_record(const uint8_t *line, size_t line_len);
/* 1: a record equals `line`, and is taken off the log. */
uint32_t boink_engine_test_host_expect(const uint8_t *line, size_t line_len);
/* The oldest record that no expect-host took, or NULL. */
const uint8_t *boink_engine_test_host_unexpected(size_t *len);
/* One file of a setup folder; an empty path for a folder with no file. */
void boink_engine_test_folder_file(const uint8_t *folder, size_t folder_len, const uint8_t *path, size_t path_len,
                                   const uint8_t *text, size_t text_len);

#ifdef __cplusplus
}
#endif

#endif
