; Typed pointer events (rows EV4 and EV8, docs/BOINK_SPECS.md 3.1 "Pointer steps"): tests/spec/pointer_tpl
; (Pointer.boink, and dvui.roc with the same ids for the DVUI walk). The web (EV2) and Blitz (EV3)
; runners refuse a pointer option, `context-click`, `long-press` and `pointer-cancel` until their
; hosts send the pointer data; when they land they add their runner to the hosts below. The macOS
; runner has its own spec, as a Mac has no finger (examples/macos/pointer_tpl/specs/pointer.scm).
; The native runner has no layout: its points and `local` are nominal (a box of 100 x 100 at the
; origin per element), so these steps check what needs no layout: the order of the events, the
; hover chain, the options (button, mods, kind, pressure, id, clicks), the capture routing, the
; long-press threshold and the order of a toggle's input, change and click handlers. The DVUI walk
; runs every step with its real geometry (its local points: tests/dvui/specs/pointer_dvui.scm); a
; press of a step presses where the element is with no move of the pointer, and `pointer-cancel`
; cancels the pointer where it is, as a window that loses the OS focus.
(test "pointers: hover chain, options, click order, wheel, capture, long press"
  (setup
    (app "tests/spec/pointer_tpl/app.roc")
    (app "tests/spec/pointer_tpl/dvui.roc" dvui)
    (hosts native dvui-walk))
  (steps
    ; hover: the chain enters outermost first and leaves innermost first, each element once
    (pointer-move (css "#inner"))
    (expect-text (css "#hov") "O+ M+ I+")
    (pointer-move (css "#pad"))
    (expect-text (css "#hov") "O+ M+ I+ I- M- O-")
    (pointer-move (css "#inner"))
    (pointer-move (css "#outer"))
    (expect-text (css "#hov") "O+ M+ I+ I- M- O- O+ M+ I+ I- M-")
    ; a finger has no hover: a touch click on the button moves no chain
    (click (css "#inner") :kind touch)
    (expect-text (css "#hov") "O+ M+ I+ I- M- O- O+ M+ I+ I- M-")
    (expect-text (css "#click") "Primary Touch id3 pr0 cl1")
    ; the options of a press and of a click
    (pointer-down (css "#pad") :button secondary :mods "Primary+Shift" :kind pen :pressure 0.5 :id 7)
    (expect-text (css "#down") "Secondary Pen primary shift id7 pr0.5 cl0")
    (pointer-up (css "#pad") :button secondary :kind pen :id 7)
    (expect-text (css "#up") "Secondary Pen id7 pr0 cl0")
    (click (css "#pad") :clicks 2 :mods "Alt")
    (expect-text (css "#click") "Primary Mouse alt id1 pr0 cl2")
    (click (css "#pad") :button middle)
    (expect-text (css "#aux") "Middle Mouse id1 pr0 cl1")
    (expect-text (css "#click") "Primary Mouse alt id1 pr0 cl2")
    (context-click (css "#pad") :mods "Shift")
    (expect-text (css "#menu") "Secondary Mouse shift id1 pr0 cl0")
    ; the order of one action: down, menu, up, aux for a right click; down, up, click for a click
    (context-click (css "#ctx"))
    (click (css "#ctx"))
    (expect-text (css "#seq") "down menu up aux down up click")
    ; Enter on a button is a click of the keyboard
    (press (css "#kb") "Enter")
    (expect-text (css "#kbout") "Keyboard")
    ; a touch held for 500 ms gives the context menu and no click; a shorter hold is a tap
    (long-press (css "#lp"))
    (expect-text (css "#lpout") "NoButton Touch id3 pr0 cl0")
    (expect-text (css "#taps") "0")
    (long-press (css "#lp") :ms 300)
    (expect-text (css "#taps") "1")
    (expect-text (css "#lpout") "NoButton Touch id3 pr0 cl0")
    ; the wheel and its zoom
    (wheel (css "#wh") 120)
    (expect-text (css "#wheel") "120 scroll")
    (wheel (css "#wh") -40 :zoom :mods "Control")
    (expect-text (css "#wheel") "-40 zoom primary")
    ; G7: a pointer that |capture took sends its moves and its end to the capturing element
    (pointer-down (css "#drag"))
    (pointer-move (css "#away"))
    (expect-text (css "#dragout") "down 1 0")
    (pointer-up (css "#away"))
    (expect-text (css "#dragout") "up 1 0")
    (pointer-move (css "#away"))
    (expect-text (css "#dragout") "up 1 1")
    (pointer-down (css "#drag"))
    (pointer-cancel (css "#away"))
    (expect-text (css "#dragout") "cancel 1 1")
    ; without |capture a finger's moves reach the next element (no implicit capture)
    (pointer-down (css "#ta") :kind touch)
    (pointer-move (css "#tb") :kind touch)
    (pointer-up (css "#tb") :kind touch)
    (expect-text (css "#touch") "0 1")
    (expect-law)))
