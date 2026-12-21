; DF7 (docs/BOINK_CONSOLIDATE.md): what a file input shows on the Blitz host. Each is a button
; "Choose file", named by its label or else by that text, then "No file chosen", the chosen
; file's name, or the number of the chosen files (the pixel goldens, at most 1 pixel in 1000:
; before a pick, after it, disabled, focused). The last one's `style` comes from the model, and
; its write keeps the shown file. Web draws its own file inputs, so only the Blitz host runs it
; (the pick's `change` is examples/upload_l3/specs, on both).
(test "A file input shows what it is and what it holds"
  (setup
    (app "tests/blitz/specs/file_input.roc")
    (hosts blitz)
    (file "hello.txt" "text/plain" "hello")
    (file "a file with a long \"name\".txt" "text/plain" "x")
    (file "notes.md" "text/markdown" "# Notes"))
  (steps
    (only blitz (size 400 190))
    (expect-visible (role button :name "Choose file"))
    (expect-visible (role button :name "Resume"))
    (expect-visible (role button :name "Locked"))
    (only blitz (host expect pixels "tests/blitz/specs/goldens/file-none.png" 32 1))
    (files (role button :name "Choose file") "hello.txt")
    (expect-text (css "#name") "hello.txt")
    (files (role button :name "Resume") "hello.txt" "notes.md")
    (files (role button :name "Locked") "notes.md")
    (files (role button :name "Styled") "a file with a long \"name\".txt")
    (only blitz (host expect pixels "tests/blitz/specs/goldens/file-chosen.png" 32 1))
    (click (role button :name "Lock"))
    (expect-disabled (role button :name "Locked") true)
    (focus (role button :name "Choose file"))
    (expect-focused (css "#plain"))
    (only blitz (host expect pixels "tests/blitz/specs/goldens/file-locked.png" 32 1))
    (expect-law)))
