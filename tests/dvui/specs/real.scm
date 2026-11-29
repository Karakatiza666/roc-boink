; The real task layer of the desktop and DVUI drivers (the engine and the walk) (docs/BOINK_SPECS.md 6.3, SP3b):
; `(host real)` first (the old `real` line), then `until` repeats a spec check and a host
; check while the loop runs on the wall clock, and `wait` runs it for a time.
(test "Real: until and wait on the wall clock"
  (setup
    (app "tests/spec/timers.roc")
    (app "tests/dvui/apps/spec_timers.roc" dvui))
  (steps
    (only desktop dvui dvui-walk (host real))
    (click (role button :name "Later"))
    (expect-text (css "#count") "count 0")
    (only desktop dvui dvui-walk
      (until 3000 (expect-text (css "#count") "count 1"))
      (wait 20)
      (until 3000 (host expect running 0)))
    (expect-law)))
