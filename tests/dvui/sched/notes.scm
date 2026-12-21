; Converted from tests/blitz/sched/notes.txt (and its DVUI twin tests/dvui/sched/notes.txt)
; by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10, SP4e).
; tests/blitz/sched/apps/notes.roc (from examples/dvui/notes_l3/notes.roc) in the simulation host
; (batch 3C): the virtual file system (`file`), a scripted chooser, a scripted child process,
; the clipboard, a watch woken by a file change, the autosave debounce and Timer.every! in
; virtual time.
(test "Sched notes"
  (setup
    (app "tests/blitz/sched/apps/notes.roc")
    (app "examples/dvui/notes_l3/notes.roc" dvui)
    (args "/n/a.txt")
    (hosts blitz dvui))
  (steps
    (only blitz dvui
      (host file "/n/a.txt" "hello")
      (host file "/n/b.txt" "second note")
      (host process wc 0 "      2\n" 30)
      (host sim))
    ; The path from the arguments: read, then watched.
    (advance 0)
    (expect-text (css "#path") "/n/a.txt")
    (expect-attr (css "#text") "value" "hello")
    ; The clock ticks on time.
    (advance 3000)
    (expect-text (css "#clock") "up 3 s")
    ; Typing: autosave 1 s after the last key; an earlier key's save never runs.
    (only blitz dvui (dispatch (css "#text") input "hello w"))
    (advance 500)
    (only blitz dvui (dispatch (css "#text") input "hello world"))
    (advance 999)
    (only blitz dvui (host expect file "/n/a.txt" "hello"))
    (advance 1)
    (only blitz dvui (host expect file "/n/a.txt" "hello world"))
    (expect-text (css "#status") "saved ")
    ; Another program changes the file: reloaded (no unsaved edits).
    (only blitz dvui (host file "/n/a.txt" "from elsewhere"))
    (advance 1)
    (expect-attr (css "#text") "value" "from elsewhere")
    (expect-text (css "#status") "reloaded ")
    ; With unsaved edits it is kept, and the status says so.
    (only blitz dvui
      (dispatch (css "#text") input "mine")
      (host file "/n/a.txt" "theirs"))
    (advance 1)
    (expect-attr (css "#text") "value" "mine")
    (expect-text (css "#status") "changed on disk ")
    ; Count runs `wc -w` (a scripted child, 30 ms).
    (click (css "#count"))
    (advance 30)
    (expect-text (css "#status") "changed on disk 2 words")
    ; Copy, then Paste appends the clipboard.
    (click (css "#copy"))
    (only blitz dvui (host expect clipboard "mine"))
    (click (css "#paste"))
    (expect-attr (css "#text") "value" "minemine")
    ; Open: a dismissed chooser, then a picked file (the watch follows the path).
    (only blitz dvui (host chooser dismiss))
    (click (css "#open"))
    (advance 1)
    (expect-text (css "#status") "nothing opened 2 words")
    (only blitz dvui (host chooser "/n/b.txt"))
    (click (css "#open"))
    (advance 1)
    (expect-text (css "#path") "/n/b.txt")
    (expect-attr (css "#text") "value" "second note")
    ; A missing file: the error is in the status line, not only on standard error.
    (only blitz dvui (host chooser "/n/gone.txt"))
    (click (css "#open"))
    (advance 1)
    (expect-text (css "#status") "error: not found: /n/gone.txt 2 words")
    ; Help opens a URL (recorded in the trace).
    (click (css "#help"))
    (advance 1)
    (only blitz dvui (host expect running 2))))
