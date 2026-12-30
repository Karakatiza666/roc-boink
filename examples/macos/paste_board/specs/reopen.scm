; MS-H1: the app gets files while no window is in sight and no `<boink:open>` is mounted. The
; host sends `reopen`, the app shows its window and mounts `<boink:open>`, and the files that
; the host kept come to it.
(test "Paste board: files opened with the window closed"
  (setup
    (app "examples/macos/paste_board/app.roc" macos)
    (file "notes.txt" "text/plain" "hello"))
  (steps
    (close-window)
    (expect-attr (role window :name "Paste Board") "visible" "false")
    (host-event "open-files" "notes.txt")
    (expect-attr (role window :name "Paste Board") "visible" "true")
    (expect-text (css "text" :nth 2) "opened: notes.txt 5 text/plain (0 refused)")
    (expect-law)))
