// The T4f probe's C ABI (probe.zig): one fiber task driven from NSTimer callbacks.
#include <stdint.h>
typedef void (*probe_cb)(int32_t step);
void probe_set_cb(probe_cb cb);
// Start a task of `steps` yields. 0 on success.
int32_t probe_start(int32_t steps);
// Resume the task: 1 when it has finished, 0 when it yielded, negative on error.
int32_t probe_resume(void);
// Yield from the running task (callable from C or Swift frames on the fiber stack).
void probe_yield(void);
// Record the stack pointer now (the deepest point of the stack used is kept).
void probe_note_sp(void);
// Release the finished task's stack. Returns 1 when its checks held.
int32_t probe_finish(void);
// Round trips of two switches each on a counter fiber; nanoseconds in total.
int32_t probe_bench(int64_t rounds, int64_t *ns_total);
// out: max stack bytes used, stack size, resumes, mapped stacks.
void probe_stats(uint64_t out[4]);
