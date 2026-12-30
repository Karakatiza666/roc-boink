; Design 0010, MV-SV2 (F1): the reads of a picked file on disk run on the IO pool, off the
; main thread. `file-on-disk` writes the setup's file to a real file, so nothing answers
; until `await-work`: the await part still says Reading. The save copies and reads the
; copy on the pool too.
(test "File inspector: a file on disk is read off the main thread"
  (setup
    (app "examples/macos/file_inspector/app.roc" macos)
    (file "hello.txt" "text/plain" "hello from a fixture\n"))
  (steps
    (host-answer "file-on-disk" "")
    (files (role button :name "Choose Files…") "hello.txt")
    (expect-visible (text "1 file"))
    (click (role button :name "Inspect"))
    (expect-visible (text "Reading hello.txt"))
    (only macos (await-work))
    (expect-visible (text "86501f780e3b0baedf53a16cae80a0defcffb5ce1bb167c09ebf9c4f2e669c87"))
    (expect-visible (text "hello from a fixture"))
    (click (role button :name "Save Copy…"))
    (only macos (await-work))
    (expect-saved "hello.txt" "hello from a fixture\n")
    (expect-visible (text "Saved to hello.txt"))
    (expect-law)))
