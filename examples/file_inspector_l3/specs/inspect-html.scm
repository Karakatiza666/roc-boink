; inspect.scm on the html twin (examples/file_inspector_l3/app.roc: a file input labeled "Choose
; file"; a drop on it picks the file, the web rule), on the web and the Blitz host. On the web the
; digest and the read are real work (Web Crypto, a Blob), so their checks wait in bounded
; `until`s (the Blitz host's real task layer runs them too; the native runner, with virtual time
; only, refuses `until`), and the URL, a `blob:` one there, is not checked.
(test "File inspector (html): inspect, save a copy, drop, clear"
  (setup
    (app "examples/file_inspector_l3/app.roc")
    (hosts web blitz)
    (file "hello.txt" "text/plain" "hello from a fixture\n")
    (file "notes.md" "text/markdown" "# Notes\n"))
  (steps
    (expect-text (css "#count") "0 files")
    (files (label "Choose file") "hello.txt")
    (expect-text (css "#count") "1 file")
    (expect-count (text "21 bytes · text/plain") 1)
    (click (role button :name "Inspect"))
    (until 3000 (expect-text (css "#sha") "86501f780e3b0baedf53a16cae80a0defcffb5ce1bb167c09ebf9c4f2e669c87"))
    (until 3000 (expect-text (css "#starts") "hello from a fixture"))
    (click (role button :name "Save Copy…"))
    (expect-saved "hello.txt" "hello from a fixture\n")
    (expect-text (css "#saved") "Saved to hello.txt")
    (drop (label "Choose file") "notes.md")
    (expect-text (css "#count") "2 files")
    (expect-count (text "8 bytes · text/markdown") 1)
    (click (role button :name "Clear"))
    (expect-text (css "#count") "0 files")
    (expect-law)))
