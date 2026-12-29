; `Frame.Input.controls` (core Controls) on tests/spec/controls.roc: a frame loop with no GPU,
; whose `#show` writes the facts it kept (the motion summed over every frame). Each `advance` is
; one vsync turn. The held keys, the
; lost focus and the pointer lock of Blitz and DVUI are host steps; tests/e2e/controls_web.mjs
; checks them in the web runtime. The DVUI walk has no key of a composition: its compositions are
; all in text fields.
(test "controls: keys, pointer, motion and buttons of a frame loop"
  (setup
    (app "tests/spec/controls.roc")
    (app "tests/spec/controls_dvui.roc" dvui)
    (hosts web blitz dvui-walk))
  (steps
    (only dvui-walk (host sim))
    ; game.js may still load when the first step runs
    (only web (until 10000 (host expect frame-stats turns 1)))
    (advance 16)
    ; a tap between two frames reads as pressed, and only in one frame
    (press (css "#keys") "a")
    (advance 16)
    (advance 16)
    (press (css "#keys") "Space")
    (advance 16)
    (press (css "#show") "Enter")
    (expect-text (css "#shown") "a 1 space 1 down [] delta 0,0 at 0,0 held [] presses 0 lock no arrivals 0 0")
    ; a key in a text field and a key of a composition are not the game's
    (press (css "#field") "a")
    (advance 16)
    (only web blitz (press (css "#keys") "a" :composing))
    (advance 16)
    (press (css "#show") "Enter")
    (expect-text (css "#shown") "a 1 space 1 down [] delta 0,0 at 0,0 held [] presses 0 lock no arrivals 0 0")
    ; the place on the surface, and the motion summed since the last frame
    (pointer-move (css "canvas"))
    (advance 16)
    (pointer-move (css "#spot"))
    (advance 16)
    (press (css "#show") "Enter")
    (expect-text (css "#shown") "a 1 space 1 down [] delta 210,160 at 310,210 held [] presses 0 lock no arrivals 0 0")
    ; a press on the surface is held until its release
    (pointer-down (css "canvas"))
    (advance 16)
    (press (css "#show") "Enter")
    (expect-text (css "#shown") "a 1 space 1 down [] delta 0,0 at 100,50 held [1] presses 1 lock no arrivals 0 0")
    (pointer-up (css "canvas"))
    (advance 16)
    (press (css "#show") "Enter")
    (expect-text (css "#shown") "a 1 space 1 down [] delta 0,0 at 100,50 held [] presses 1 lock no arrivals 0 0")
    ; a press off the surface is not the game's
    (pointer-down (css "#spot"))
    (advance 16)
    (press (css "#show") "Enter")
    (expect-text (css "#shown") "a 1 space 1 down [] delta 210,160 at 310,210 held [] presses 1 lock no arrivals 0 0")
    (pointer-up (css "#spot"))
    ; an arrival turn takes no edge: the frame after it sees none twice
    (press (css "#keys") "p")
    (advance 16)
    (only web (wait 200))
    (only blitz dvui-walk (await-work))
    (advance 16)
    (press (css "#show") "Enter")
    (expect-text (css "#shown") "a 1 space 1 down [] delta 210,160 at 310,210 held [] presses 1 lock no arrivals 1 0")
    ; Blitz and DVUI: held keys, their release on a lost focus, and the raw motion under the lock
    (only blitz dvui-walk (host keydown "a"))
    (only blitz dvui-walk (host keydown "ArrowUp"))
    (only blitz dvui-walk (advance 16))
    (only blitz dvui-walk (press (css "#show") "Enter"))
    (only blitz dvui-walk (expect-text (css "#shown") "a 2 space 1 down [UpA] delta 210,160 at 310,210 held [] presses 1 lock no arrivals 1 0"))
    (only blitz dvui-walk (host window-blur))
    (only blitz dvui-walk (advance 16))
    (only blitz dvui-walk (press (css "#show") "Enter"))
    (only blitz dvui-walk (expect-text (css "#shown") "a 2 space 1 down [] delta 210,160 at 310,210 held [] presses 1 lock no arrivals 1 0"))
    (only blitz dvui-walk (pointer-down (css "#lock")))
    (only blitz dvui-walk (host raw-motion 7 -3))
    (only blitz dvui-walk (advance 16))
    (only blitz dvui-walk (press (css "#show") "Enter"))
    (only blitz dvui-walk (expect-text (css "#shown") "a 2 space 1 down [] delta -73,77 at 20,130 held [] presses 1 lock yes arrivals 1 0"))
    (expect-law)))
