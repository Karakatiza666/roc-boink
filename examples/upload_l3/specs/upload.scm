; The upload example (examples/upload_l3/app.roc; from Joy's upload_test): a picked file stays
; in the browser. `files` sets it on the file input, `on_file_with` gets its FileInfo,
; `digest_file!` hashes it with crypto.subtle and `post_file!` sends it to serve.mjs's POST
; /upload (real time: bounded `until`s). `digest!` hashes bytes from Roc: sha256("abc").
; `save_copy!` and `save_file!` save files (`expect-saved`: the bytes of the last save to a
; name). A file dropped on the input is picked as a chosen one. The 79 bytes' hex is their
; sha256sum.
(test "Upload: a picked file is hashed, posted, saved; a dropped file is picked"
  (setup
    (app "examples/upload_l3/app.roc")
    (hosts web)
    (file "notes.txt" "text/plain" "Joy streams these bytes straight from the browser. The wasm never copies them.\n")
    (file "drop.txt" "text/plain" "abc"))
  (steps
    (expect-text (css "#picked") "picked: no file yet")
    (files (css "#file") "notes.txt")
    (expect-text (css "#picked") "picked: notes.txt (79 bytes, text/plain)")
    (until 3000 (expect-text (css "#hash") "sha256: 8c42a10b9677385bcd3ac511337917a9e2055f38cb54610727c38c5e90879995"))
    (click (css "#upload"))
    (until 3000 (expect-text (css "#status") "upload status 200"))
    (click (css "#hash-text"))
    (until 3000 (expect-text (css "#text-hash") "abc: ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
    (click (css "#save-copy"))
    (expect-text (css "#saved") "saved copy of notes.txt")
    (expect-saved "copy of notes.txt" "Joy streams these bytes straight from the browser. The wasm never copies them.\n")
    (click (css "#save-hashes"))
    (expect-saved "hashes.txt" "8c42a10b9677385bcd3ac511337917a9e2055f38cb54610727c38c5e90879995\nba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\n")
    (drop (css "#file") "drop.txt")
    (expect-text (css "#picked") "picked: drop.txt (3 bytes, text/plain)")
    (until 3000 (expect-text (css "#hash") "sha256: ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
