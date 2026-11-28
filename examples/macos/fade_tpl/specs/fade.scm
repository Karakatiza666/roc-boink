; The Core Animation player (platforms/macos/host/Anim.swift, step M16) on the fake clock: the
; values a layer has at fixed times, read from `presentation()` on the Mac and computed from
; the spec text on the Linux test host (anim_eval.zig). `fade({ duration: 200 })` is linear:
; opacity 0.5 at 100 ms. The twin of the DVUI lines in examples/dvui_tpl/fade/fade.txt.
; - intro: 0, 0.5, 1 at 0, 100, 200 ms after the show;
; - outro: the text stays, one block leaving, until its outro ends (`boink_engine_left`);
; - revive: a show 50 ms into the outro goes on from opacity 0.75 (the progress rule);
; - FLIP: `rotate` moves c before a and b; each plays from its old place (`my` 1, the whole
;   delta) to its new one (0), half way at 100 ms;
; - reduced motion: no play; the outro ends at once, the intro shows the own state.
; The screenshot at 100 ms into the intro is for a person to look at (the Mac runner writes
; it, the Linux host does not); nothing compares it.
(test "Fade: intro, outro, revive, FLIP, reduced motion"
  (setup
    (app "examples/macos/fade_tpl/app.roc" macos))
  (steps
    (expect-absent (text "hello"))
    (click (role button :name "toggle"))
    (only macos
      (expect-anim (text "hello") "opacity=0")
      (advance 100)
      (expect-anim (text "hello") "opacity=0.5")
      (screenshot "fade_tpl-intro-100ms.png")
      (advance 100)
      (expect-anim (text "hello") "opacity=1"))
    (click (role button :name "toggle"))
    (only macos
      (expect-leaving 1)
      (expect-anim (text "hello") "opacity=1")
      (advance 100)
      (expect-anim (text "hello") "opacity=0.5")
      (expect-leaving 1)
      (advance 100)
      (expect-leaving 0))
    (expect-absent (text "hello"))
    (click (role button :name "toggle"))
    (only macos (advance 200))
    (click (role button :name "toggle"))
    (only macos
      (advance 50)
      (expect-anim (text "hello") "opacity=0.75"))
    (click (role button :name "toggle"))
    (only macos
      (expect-leaving 0)
      (expect-anim (text "hello") "opacity=0.75")
      (advance 20)
      (expect-anim (text "hello") "opacity=0.85")
      (advance 30)
      (expect-anim (text "hello") "opacity=1"))
    (expect-count (text "hello") 1)
    (click (role button :name "rotate"))
    (only macos
      (expect-anim (text "c") "my=1")
      (expect-anim (text "a") "my=1")
      (advance 100)
      (expect-anim (text "c") "my=0.5")
      (expect-anim (text "b") "my=0.5 opacity=1")
      (advance 100)
      (expect-anim (text "c") "my=0")
      (motion reduce))
    (click (role button :name "toggle"))
    (only macos (expect-leaving 0))
    (expect-absent (text "hello"))
    (click (role button :name "toggle"))
    (only macos (expect-anim (text "hello") "opacity=1"))
    (click (role button :name "rotate"))
    (only macos (expect-anim (text "b") "my=0"))
    (expect-law)))
