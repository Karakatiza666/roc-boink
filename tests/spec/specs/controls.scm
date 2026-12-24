; `Frame.Input.controls` (core Controls) on tests/spec/controls.roc: a frame loop with no GPU,
; whose `#show` writes the facts it kept (the motion summed over every frame). Each `advance` is
; one vsync turn. The held keys, the
; lost focus and the pointer lock of Blitz are host steps; tests/e2e/controls_web.mjs checks
; them in the web runtime.
(test "controls: keys, pointer, motion and buttons of a frame loop"
  (setup
    (app "tests/spec/controls.roc")
    (hosts web blitz))
  (steps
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
    (press (css "#keys") "a" :composing)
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
    (only blitz (await-work))
    (advance 16)
    (press (css "#show") "Enter")
    (expect-text (css "#shown") "a 1 space 1 down [] delta 210,160 at 310,210 held [] presses 1 lock no arrivals 1 0")
    ; Blitz: held keys, their release on a lost focus, and the raw motion under the lock
    (only blitz (host keydown "a"))
    (only blitz (host keydown "ArrowUp"))
    (only blitz (advance 16))
    (only blitz (press (css "#show") "Enter"))
    (only blitz (expect-text (css "#shown") "a 2 space 1 down [UpA] delta 210,160 at 310,210 held [] presses 1 lock no arrivals 1 0"))
    (only blitz (host window-blur))
    (only blitz (advance 16))
    (only blitz (press (css "#show") "Enter"))
    (only blitz (expect-text (css "#shown") "a 2 space 1 down [] delta 210,160 at 310,210 held [] presses 1 lock no arrivals 1 0"))
    (only blitz (pointer-down (css "#lock")))
    (only blitz (host raw-motion 7 -3))
    (only blitz (advance 16))
    (only blitz (press (css "#show") "Enter"))
    (only blitz (expect-text (css "#shown") "a 2 space 1 down [] delta -73,77 at 20,130 held [] presses 1 lock yes arrivals 1 0"))
    (expect-law)))
