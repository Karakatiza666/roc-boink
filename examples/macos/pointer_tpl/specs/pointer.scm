; The pointer events of the macOS host (row EV7, docs/BOINK_SPECS.md 6.21): examples/macos/pointer_tpl.
; The runner sends what the host's event monitor sends (platforms/macos/host/Pointer.swift) on a
; nominal box per element, as the native runner does, with the Mac's rules: a mouse and a pen (no
; finger), Control is the secondary modifier and Command the primary, a secondary press also sends
; `contextmenu`, an event goes to the elements from the target up, a captured pointer's moves and
; its end go to the capturing element wherever the step points (G7), and a control acts before the
; click of the elements around it (G4). The texts of the template are `css "text"` @0 to @14 in the
; order of its Model: hover, down, up, click, aux, menu, seq, wheel, drag, lock, rel, samples, l1,
; l2, l3; the boxes are `css "box"` @0 to @13 in document order (the two checkboxes @0, @1).
(test "pointers: hover chain, options, click order, wheel, capture, lock"
  (setup
    (app "examples/macos/pointer_tpl/app.roc" macos))
  (steps
    ; hover: the chain enters outermost first and leaves innermost first, each element once
    (pointer-move (css "box" :nth 2))
    (expect-text (css "text" :nth 0) "O+ M+ I+")
    (pointer-move (css "box" :nth 3))
    (expect-text (css "text" :nth 0) "O+ M+ I+ I- M- O-")
    ; the options of a press and of a release: a secondary press also asks for the context menu
    (pointer-down (css "box" :nth 3) :button secondary :mods "Primary+Shift" :kind pen :pressure 0.5 :id 7)
    (expect-text (css "text" :nth 1) "Secondary Pen primary shift id7 pr0.5 cl0")
    (expect-text (css "text" :nth 5) "Secondary Pen primary shift id7 pr0 cl0")
    (pointer-up (css "box" :nth 3) :button secondary :kind pen :id 7)
    (expect-text (css "text" :nth 2) "Secondary Pen id7 pr0 cl0")
    (expect-text (css "text" :nth 4) "Secondary Pen id7 pr0 cl1")
    ; a click: down, up and the click with its count; another button gives its auxclick
    (click (css "box" :nth 3) :clicks 2 :mods "Alt")
    (expect-text (css "text" :nth 3) "Primary Mouse alt id1 pr0 cl2")
    (click (css "box" :nth 3) :button middle)
    (expect-text (css "text" :nth 4) "Middle Mouse id1 pr0 cl1")
    (expect-text (css "text" :nth 3) "Primary Mouse alt id1 pr0 cl2")
    (context-click (css "box" :nth 3) :mods "Shift")
    (expect-text (css "text" :nth 5) "Secondary Mouse shift id1 pr0 cl0")
    ; the order of one action: down, menu, up, aux for a right click; down, up, click for a click
    (context-click (css "box" :nth 4))
    (click (css "box" :nth 4))
    (expect-text (css "text" :nth 6) "down menu up aux down up click")
    ; the wheel and its zoom (Control is the secondary modifier on a Mac)
    (wheel (css "box" :nth 5) 120)
    (expect-text (css "text" :nth 7) "120 scroll")
    (wheel (css "box" :nth 5) -40 :zoom :mods "Control")
    (expect-text (css "text" :nth 7) "-40 zoom secondary")
    ; G7: a pointer that |capture took sends its moves and its end to the capturing element
    (pointer-down (css "box" :nth 6))
    (pointer-move (css "box" :nth 7))
    (expect-text (css "text" :nth 8) "down 1 0")
    (pointer-up (css "box" :nth 7))
    (expect-text (css "text" :nth 8) "up 1 0")
    (pointer-move (css "box" :nth 7))
    (expect-text (css "text" :nth 8) "up 1 1")
    (pointer-down (css "box" :nth 6))
    (pointer-cancel (css "box" :nth 7))
    (expect-text (css "text" :nth 8) "cancel 1 1")
    ; the app lets the captured pointer go: its moves go to the element under it
    (pointer-down (css "box" :nth 9))
    (pointer-move (css "box" :nth 7))
    (pointer-up (css "box" :nth 7))
    (expect-text (css "text" :nth 10) "0")
    ; lock: the press locks the pointer, the release ends it; Escape ends it too
    (pointer-down (css "box" :nth 8))
    (expect-text (css "text" :nth 9) "locked")
    (pointer-up (css "box" :nth 8))
    (expect-text (css "text" :nth 9) "free")
    (pointer-down (css "box" :nth 8))
    (expect-text (css "text" :nth 9) "locked")
    (press "Escape")
    (expect-text (css "text" :nth 9) "free")
    (pointer-up (css "box" :nth 8))
    ; the samples of a move: one on a host that sends a move at a time
    (pointer-move (css "box" :nth 10))
    (expect-text (css "text" :nth 11) "samples 1")
    ; G4: the row's click runs after the checkbox's change and sees its value
    (click (css "checkbox" :nth 0))
    (expect-text (css "text" :nth 12) "hT cT")
    (click (css "checkbox" :nth 0))
    (expect-text (css "text" :nth 12) "hT cT hF cF")
    (click (css "checkbox" :nth 1))
    (expect-text (css "text" :nth 13) "h cT")
    ; a button acts first, then the elements around it get the click
    (click (role button :name "go"))
    (expect-text (css "text" :nth 14) "button box")
    (expect-law)))
