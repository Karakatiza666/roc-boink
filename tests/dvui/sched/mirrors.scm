; Converted from tests/blitz/sched/mirrors.txt (and its DVUI twin
; tests/dvui/sched/mirrors.txt) by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10,
; SP4e). tests/blitz/sched/apps/mirrors.roc (from examples/dvui/mirrors_l3/mirrors.roc, phase 11):
; nested Task.all!/race!/timeout! in the simulation host. Each package races two mirrors (the
; second starts 50 ms later) under a 2 s timeout; the notice races a constant. HTTP is the
; script's routes.
(test "Sched mirrors"
  (setup
    (app "tests/blitz/sched/apps/mirrors.roc")
    (app "examples/dvui/mirrors_l3/mirrors.roc" dvui)
    (args "http://a.test")
    (hosts blitz dvui))
  (steps
    (only blitz dvui
      (host route GET "http://a.test/a/roc" 200 "a10" 100)
      (host route GET "http://a.test/b/roc" 200 "b10" 30)
      (host route GET "http://a.test/a/zig" 200 "a20" 20)
      (host route GET "http://a.test/b/zig" 200 "b20" 20)
      (host route GET "http://a.test/a/dvui" 200 "a30" 3000)
      (host route GET "http://a.test/b/dvui" 200 "b30" 3000)
      (host route GET "http://a.test/notice" 200 "hello" 10)
      (host sim))
    (expect-text (css "label" :nth 0) "loading...")
    ; zig: mirror a wins at 20 ms (b is canceled in its sleep); roc: b wins at 80 ms
    ; (a is canceled in its request).
    (advance 100)
    (expect-text (css "label" :nth 0) "loading...")
    ; dvui times out at 2 s: both of its requests are canceled.
    (advance 1900)
    (expect-text (css "label" :nth 0) "roc: b10\nzig: a20\ndvui: timed out")
    (only blitz dvui (host expect running 0))
    ; Reload in the middle of a load: the whole tree is canceled, a new one starts.
    (click (css "#reload"))
    (advance 50)
    (click (css "#reload"))
    (advance 10)
    (expect-text (css "label" :nth 0) "loading...")
    (advance 2000)
    (expect-text (css "label" :nth 0) "roc: b10\nzig: a20\ndvui: timed out")
    (only blitz dvui (host expect running 0))))
