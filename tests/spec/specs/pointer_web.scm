; Row EV2, the web's own pointer checks (docs/BOINK_SPECS.md 3.1 "Pointer steps"): what the shared
; pointer.scm and pointer_values.scm cannot tell on the other runners, on tests/spec/pointer_tpl
; (the elements after `#l7`). The point of `local` in the box of the handler's element; a click of
; a key at the centre of the element; a wheel turn of lines in px; a prevented wheel that holds
; its box's scroll while another box scrolls; the samples of a real move; a toggle's `input`
; before its `change`; G4's held click that runs before the next action (R-d), that skips a row
; the change made leave, and a prevented
; click and one of a selected radio button that run at once, in the click's task (R-b, R-c); the
; click of a label, which runs the row's handler once (G6: Playwright's `click` of a label clicks
; its field, so `el.click()` of the label in the page); the
; pointer lock and its end by `ctx.unlock_pointer!()`; a capture that `ctx.release_pointer!`
; gives back; a real finger whose moves reach the next element (no implicit capture).
(test "pointers on the web: local, keys, wheel, samples, order, lock, release, a finger"
  (setup
    (app "tests/spec/pointer_tpl/app.roc")
    (hosts web))
  (steps
    (pointer-down (css "#lkid"))
    (pointer-up (css "#lkid"))
    (expect-text (css "#at") "60 250")
    (press (css "#kc") "Enter")
    (expect-text (css "#kcout") "40 Keyboard")
    (only web (host wheel-lines "#wl" 3))
    (expect-text (css "#wlout") "60")
    (wheel (css "#wp") 120)
    (wheel (css "#sb2") 120)
    (expect-text (css "#scout") "/moved")
    (pointer-move (css "#ink"))
    (expect-text (css "#inkout") "1")
    (click (css "#c8"))
    (expect-text (css "#l8") "i h")
    (only web (host click-now "!#c6a|#c6b" "#l6" "c h d "))
    (click (css "#c9"))
    (expect-text (css "#l9") "h u")
    (only web (host click-now "#c4" "#l4" "c "))
    (only web (host click-now "#size-s" "#l5" "c "))
    (only web (host click-now "#r7 label" "#l7" "c "))
    (pointer-down (css "#lk"))
    (expect-text (css "#locks") "T")
    (pointer-up (css "#lk"))
    (expect-text (css "#locks") "TF")
    (pointer-down (css "#rel"))
    (pointer-move (css "#away"))
    (pointer-up (css "#away"))
    (expect-text (css "#dragout") "0 1")
    (expect-text (css "#relout") "")
    (only web (host touch-drag "#ta" "#tb"))
    (expect-text (css "#touch") "0 1")
    (expect-law)))
