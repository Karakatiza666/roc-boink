; `Gpu.wait!` on a device with no timestamps (kind 138): `busy_ns` is the clock's time and
; `exact` False. The page script hides the feature (tests/spec/gpu/www/test-page.html). Web only:
; hostlib/gpu has this in gpu_test.zig.
(test "GPU send: with no timestamps the time of a list is the clock's"
  (setup
    (app "tests/spec/gpu.roc")
    (hosts web))
  (steps
    (only web (host page-script no-timestamps))
    (click (css "#results"))
    (until 20000 (expect-text (css "#log") "sum 20, clock, timestamps no; read 21; dispatch 23; waits 3:30:9, 1:10:7, 2:20:8; again invalid; unknown invalid; stale invalid command 1, around 25; unfit sent, wait invalid"))
    (expect-law)))
