; Storage and a picked file on the Blitz driver (ST1c, docs/BOINK_SPECS.md 6.13): the store
; the setup seeds shows from the start; `files` picks a setup file on the file input, which
; reads it, hashes it (SHA-256 of the 21 bytes) and gives its spec URL; a range read, a saved
; copy and saved bytes (recorded under the suggested name: no save panel in a spec); a key
; stored, listed and forgotten; the file released, so a read finds it gone; a drop on the file
; input runs its drop handler, then picks the file; a reload starts the app again with the
; store as the app left it, its picked file gone. Only the Blitz host runs it (the spec URL and
; the file input's drop are the Blitz host's; ST1b's file_inspector spec is the shared one).
(test "Files: storage, a picked file, saves and a reload on the Blitz host"
  (setup
    (app "tests/blitz/specs/files.roc")
    (hosts blitz)
    (local-storage "seeded" "from the setup")
    (session-storage "tab" "2")
    (file "hello.txt" "text/plain" "hello from a fixture\n")
    (file "notes.md" "text/markdown" "# Notes\n"))
  (steps
    (expect-text (css "#seeded") "seeded: from the setup")
    (expect-text (css "#session") "tab: 2")
    (expect-text (css "#picked") "picked: none")
    (files (label "File") "hello.txt")
    (expect-text (css "#info") "1: hello.txt (21 bytes, text/plain)")
    (expect-text (css "#text") "hello from a fixture")
    (expect-text (css "#hash") "86501f780e3b0baedf53a16cae80a0defcffb5ce1bb167c09ebf9c4f2e669c87")
    (expect-text (css "#url") "file://<spec>/hello.txt")
    (click (role button :name "Range"))
    (expect-text (css "#part") "from")
    (click (role button :name "Save copy"))
    (expect-saved "copy of hello.txt" "hello from a fixture\n")
    (expect-text (css "#saved") "saved copy of hello.txt")
    (click (role button :name "Save note"))
    (expect-saved "note.txt" "made here")
    (click (role button :name "Store"))
    (expect-storage "picked" "hello.txt")
    (click (role button :name "Keys"))
    (expect-text (css "#keys") "picked,seeded")
    (click (role button :name "Release"))
    (click (role button :name "Read"))
    (expect-text (css "#text") "gone")
    (drop (label "File") "notes.md")
    (expect-text (css "#dropped") "drops 1")
    (expect-text (css "#info") "2: notes.md (8 bytes, text/markdown)")
    (expect-text (css "#text") "# Notes")
    (reload)
    (expect-text (css "#info") "no file")
    (expect-text (css "#seeded") "seeded: from the setup")
    (expect-text (css "#picked") "picked: hello.txt")
    (expect-text (css "#session") "tab: 3")
    (click (role button :name "Read"))
    (expect-text (css "#text") "gone")
    (click (role button :name "Forget"))
    (expect-no-storage "picked")
    (expect-storage "seeded" "from the setup")
    (expect-law)))
