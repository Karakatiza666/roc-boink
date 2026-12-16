; ST10: `io.exclusive!` (tests/spec/exclusive.roc). One task takes the lock "l", takes the same name
; inside the section (the host answers `Failed` at once: waiting would never end), and takes "l" again
; after the first section ended (the hold was released). The web host takes the locks from the add-on
; locks.js (Web Locks), the native runner and the Blitz and DVUI hosts from their lock tables.
(test "exclusive!: a nested take fails at once and a released lock is free again"
  (setup
    (app "tests/spec/exclusive.roc")
    (app "tests/dvui/apps/spec_exclusive.roc" dvui)
    (seed 1)
    (hosts web native blitz dvui))
  (steps
    (click (css "#go"))
    (expect-text (css "#log") "held,nested: failed exclusive: already held by this task,again: ok")
    (expect-law)))
