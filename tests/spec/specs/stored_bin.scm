; A `Stored` with `Codec.bin` on the Blitz and DVUI hosts (ST5): kinds 74 and 75 keep the bytes
; as base64 text in the local area, so the one file holds text and bytes. The setup seeds
; `count` as the bytes of `Bin` 5 (B1, then 5 as eight bytes: "sQUAAAAAAAAA"), `bad` as text that
; is not base64 (the read is `Failed`, status 6), and no `none` (`Missing`). A write stores the bytes as
; base64 text and its reply comes after the host's write; a clear (76) removes the keys of an
; area, and 77 answers granted. The step with `call` is the hosts': an unknown kind asked
; off a task answers 3 (it was a fatal error).
(test "Stored bytes: Codec.bin on the native hosts"
  (setup
    (app "tests/spec/stored_bin.roc")
    (app "tests/dvui/apps/spec_stored_bin.roc" dvui)
    (hosts blitz dvui)
    (seed 1)
    (local-storage "count" "sQUAAAAAAAAA")
    (local-storage "bad" "not base64!"))
  (steps
    (expect-text (css "#n") "n: 5")
    (expect-text (css "#bad") "bad: failed not base64")
    (expect-text (css "#none") "none: missing")
    (click (role button :name "Add"))
    (expect-text (css "#n") "n: 6")
    (expect-text (css "#state") "kept")
    (expect-storage "count" "sQYAAAAAAAAA")
    (click (role button :name "Tab"))
    (click (role button :name "Keys"))
    (expect-text (css "#keys") "bad,count")
    (click (role button :name "Durable"))
    (expect-text (css "#durable") "durable")
    (reload)
    (expect-text (css "#n") "n: 6")
    (expect-text (css "#bad") "bad: failed not base64")
    (click (role button :name "Clear tab"))
    (click (role button :name "Keys"))
    (expect-text (css "#keys") "bad,count")
    (click (role button :name "Forget"))
    (expect-no-storage "count")
    (click (role button :name "Add"))
    (expect-storage "count" "sQcAAAAAAAAA")
    (click (role button :name "Clear"))
    (expect-no-storage "count")
    (expect-no-storage "bad")
    (click (role button :name "Keys"))
    (expect-text (css "#keys") "")
    (only blitz dvui (host expect call 99 3))
    (expect-law)))
