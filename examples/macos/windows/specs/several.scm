; MS-W2: note windows from an `{#each}` of `<window>`. A window that opens comes to the front as
; the key window. A `shortcut` in a window applies while that window is the key window, and
; `ctx.focus!` brings the window of its element to the front. A close request of a note window
; unmounts it.
(test "Windows: several windows and the key window"
  (setup
    (app "examples/macos/windows/app.roc" macos))
  (steps
    (click (role button :name "New window"))
    (click (role button :name "New window"))
    (expect-count (role window :name "Note 1") 1)
    (expect-count (role window :name "Note 2") 1)
    (fill (label "Note 1 text") "One")
    (fill (label "Note 2 text") "Two")
    (expect-attr (role window :name "Note 2") "edited" "true")
    ; Note 2 opened last: Command-S saves it, and the main window's Command-N waits.
    (press "Meta+s")
    (expect-attr (role window :name "Note 2") "edited" "false")
    (expect-attr (role window :name "Note 1") "edited" "true")
    (press "Meta+n")
    (expect-visible (text "Answer: none. New notes: 0"))
    (click (role button :name "Show note 1"))
    (press "Meta+s")
    (expect-attr (role window :name "Note 1") "edited" "false")
    (click (role button :name "Show main"))
    (press "Meta+n")
    (expect-visible (text "Answer: none. New notes: 1"))
    (click (role button :name "Save note 2"))
    (expect-visible (text "Note windows: 2. Quit order: none"))
    (expect-law)))
