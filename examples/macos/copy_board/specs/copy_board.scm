; Core Clipboard on macOS (design 0010 3.12): empty at the start, a copy and a paste from a
; handler and from a task, and an empty text reads as `Empty`. `io 40` and `io 41` stage the
; answers a host gives when it cannot.
(test "CopyBoard: copy and paste, by a handler and by code"
  (setup
    (app "examples/macos/copy_board/app.roc" macos))
  (steps
    (click (role button :name "Paste"))
    (expect-visible (text "empty"))
    (click (role button :name "Copy"))
    (click (role button :name "Paste by code"))
    (expect-visible (text "text: from a handler"))
    (click (role button :name "Copy by code"))
    (expect-visible (text "written"))
    (click (role button :name "Paste"))
    (expect-visible (text "text: from a task"))
    (click (role button :name "Copy nothing"))
    (click (role button :name "Paste by code"))
    (expect-visible (text "empty"))
    (host-answer "io 40" "" :status 5)
    (click (role button :name "Paste"))
    (expect-visible (text "denied"))
    (expect-host "io 40 \"\"")
    (host-answer "io 41" "the pasteboard is gone" :status 3)
    (click (role button :name "Copy by code"))
    (expect-visible (text "not here: the pasteboard is gone"))
    (expect-host "io 41 \"from a task\"")
    (expect-law)))
