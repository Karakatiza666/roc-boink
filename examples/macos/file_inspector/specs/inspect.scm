; Inspect shows the file's size, type, SHA-256, preview and file URL (upstream
; examples/file-inspector tests/specs/inspect.scm, with the fixture in the setup). Save Copy…
; saves the same bytes (recorded under the suggested name: no save panel in a spec). A drop
; on the drop zone adds a second file; Clear drops both handles. A drag of the title out of the
; app sends `dragged`, unless it is canceled.
(test "File inspector: inspect, save a copy, drop, clear"
  (setup
    (app "examples/macos/file_inspector/app.roc" macos)
    (file "hello.txt" "text/plain" "hello from a fixture\n")
    (file "notes.md" "text/markdown" "# Notes\n"))
  (steps
    (expect-visible (text "0 files"))
    (files (role button :name "Choose Files…") "hello.txt")
    (expect-visible (text "1 file"))
    (expect-visible (text "21 bytes · text/plain"))
    (click (role button :name "Inspect"))
    (expect-visible (text "86501f780e3b0baedf53a16cae80a0defcffb5ce1bb167c09ebf9c4f2e669c87"))
    (expect-visible (text "hello from a fixture"))
    (expect-visible (text "file://<spec>/hello.txt"))
    (host-event "drag-out cancel" "hello.txt")
    (expect-host "drag file hello.txt")
    (expect-absent (text "Dragged hello.txt"))
    (host-event "drag-out" "hello.txt")
    (expect-host "drag file hello.txt")
    (expect-visible (text "Dragged hello.txt"))
    (click (role button :name "Save Copy…"))
    (expect-saved "hello.txt" "hello from a fixture\n")
    (expect-visible (text "Saved to hello.txt"))
    (drop (css "drop-zone") "notes.md")
    (expect-visible (text "2 files"))
    (expect-visible (text "8 bytes · text/markdown"))
    (click (role button :name "Clear"))
    (expect-visible (text "0 files"))
    (expect-law)))
