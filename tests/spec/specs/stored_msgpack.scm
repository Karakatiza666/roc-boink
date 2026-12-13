; A `Stored` with `Codec.msgpack` on the web, Blitz and DVUI hosts (ST4, ST5): kinds 74 and 75 keep the bytes
; as base64 text in the local area, so the one file holds text and bytes. The setup seeds
; `count` as the MessagePack bytes of 5 (the one byte 05: "BQ=="), `bad` as text that
; is not base64 (the read is `Failed`, status 6), and no `none` (`Missing`). A write stores the bytes as
; base64 text and its reply comes after the host's write; a clear (76) removes the keys of an
; area. `stored_native.scm` has the native hosts' own answers (77 granted, an unknown kind).
(test "Stored bytes: Codec.msgpack on the web and native hosts"
  (setup
    (app "tests/spec/stored_msgpack.roc")
    (app "tests/dvui/apps/spec_stored_msgpack.roc" dvui)
    (hosts web blitz dvui)
    (seed 1)
    (local-storage "count" "BQ==")
    (local-storage "bad" "not base64!"))
  (steps
    (expect-text (css "#n") "n: 5")
    (expect-text (css "#bad") "bad: failed not base64")
    (expect-text (css "#none") "none: missing")
    (click (role button :name "Add"))
    (expect-text (css "#n") "n: 6")
    (expect-text (css "#state") "kept")
    (expect-storage "count" "Bg==")
    (click (role button :name "Tab"))
    (click (role button :name "Keys"))
    (expect-text (css "#keys") "bad,count")
    (reload)
    (expect-text (css "#n") "n: 6")
    (expect-text (css "#bad") "bad: failed not base64")
    (click (role button :name "Clear tab"))
    (click (role button :name "Keys"))
    (expect-text (css "#keys") "bad,count")
    (click (role button :name "Forget"))
    (expect-no-storage "count")
    (click (role button :name "Add"))
    (expect-storage "count" "Bw==")
    (click (role button :name "Clear"))
    (expect-no-storage "count")
    (expect-no-storage "bad")
    (click (role button :name "Keys"))
    (expect-text (css "#keys") "")
    (expect-law)))
