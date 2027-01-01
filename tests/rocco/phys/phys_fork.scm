; The forking physics service of packages/rocco (RoccoWorker.phys, Pile.roc) on DVUI with a pool
; of 4 lanes: a pile that forks each step (the narrow phase and the solve in parts) gives the
; answers of the sequential path (Service.step) at every step. No part or answer of a part is
; copied (fork-copies). Run with the rocconstein checkout at .tmp/rocconstein
; (scripts/fetch-rocconstein.sh): SPECS="tests/rocco/phys/phys_fork.scm
; tests/rocco/phys/phys_fork_one.scm" zig build spec-dvui. The web runs: tests/rocco/phys/web.mjs.
(test "rocco phys: the forked physics service, pool 4"
  (setup
    (app "tests/rocco/phys/app.roc")
    (app "tests/rocco/phys/app_dvui.roc" dvui)
    (seed 1)
    (hosts dvui))
  (steps
    (only dvui (worker-pool 4))
    (click (css "#phys"))
    (only dvui
      (await-work)
      (expect-text (css "#log") "phys: 40 same 0 differ, parts 3/3, hash 640355990")
      (host expect fork-copies 0))
    (expect-law)))
