; examples/macos/file_inspector/specs/inspect.scm on the DVUI twin
; (examples/dvui/file_inspector_l3/file_inspector.roc: a file button labeled "Choose file" with `on_picked`), with
; ids for the texts (ST1b). Inspect shows the file's SHA-256, the first line of its first 64
; bytes and its URL; Save Copy… saves the same bytes (recorded under the suggested name: no save
; dialog in a spec). A drop on the file button adds a second file; Clear drops both handles.
; The html twin (examples/file_inspector_l3/app.roc) runs inspect-html.scm on the web and the Blitz host:
; on the web the digest and the read are real work, so its checks wait in `until`s, which the
; DVUI drivers run only on the real task layer (a `host real` line of their own), and its URL
; is a `blob:` one. An example spec with an html app must name `web` among its hosts
; (spec-web.sh --apps), so this one has the DVUI app alone.
(test "File inspector: inspect, save a copy, drop, clear"
  (setup
    (app "examples/dvui/file_inspector_l3/file_inspector.roc" dvui)
    (hosts dvui dvui-walk)
    (seed 1)
    (file "hello.txt" "text/plain" "hello from a fixture\n")
    (file "notes.md" "text/markdown" "# Notes\n"))
  (steps
    (expect-text (css "#count") "0 files")
    (files (label "Choose file") "hello.txt")
    (expect-text (css "#count") "1 file")
    (expect-count (text "21 bytes · text/plain") 1)
    (click (role button :name "Inspect"))
    (expect-text (css "#sha") "86501f780e3b0baedf53a16cae80a0defcffb5ce1bb167c09ebf9c4f2e669c87")
    (expect-text (css "#starts") "hello from a fixture")
    (expect-text (css "#url") "file://<spec>/hello.txt")
    (click (role button :name "Save Copy…"))
    (expect-saved "hello.txt" "hello from a fixture\n")
    (expect-text (css "#saved") "Saved to hello.txt")
    (drop (label "Choose file") "notes.md")
    (expect-text (css "#count") "2 files")
    (expect-count (text "8 bytes · text/markdown") 1)
    (click (role button :name "Clear"))
    (expect-text (css "#count") "0 files")
    (expect-law)))
