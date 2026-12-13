; `View.persist` (ST8) on the runners that model the store: a text key (`theme`), a `Codec.msgpack` key
; (`n`: base64 text in the local area) and a `Codec.msgpack` key whose seeded bytes (0xC1, a byte MessagePack never uses) do not decode
; (`bad`). The node reads at mount (the seeded `theme` replaces the model's `light`; `n` is
; missing, so the model keeps 0 and nothing is written: a write at mount would leave a key
; `n`), stores after a change (not after a change of another field), takes another window's
; change (`storage-changed KEY VALUE`; `storage-changed KEY` is a removal: the model keeps its
; value and `note` says `removed`), stores again after the removal, and reads again after a
; `reload`. A value that is not base64 reads as `failed`, bytes that do not decode as `invalid`. A key of another name changes nothing: after it the
; `n` event is the sync point, and the note (a reread of `bad` would say `invalid`) is still `failed`.
(test "View.persist: read at mount, store after a change, other windows' changes"
  (setup
    (app "tests/spec/persist.roc")
    (app "tests/dvui/apps/spec_persist.roc" dvui)
    (hosts native web blitz dvui)
    (seed 1)
    (local-storage "theme" "dark")
    (local-storage "bad" "wQ=="))
  (steps
    (expect-text (css "#theme") "theme: dark")
    (expect-text (css "#n") "n: 0")
    (expect-text (css "#bad") "bad: 3")
    (expect-text (css "#note") "note: invalid")
    (expect-storage "theme" "dark")
    (expect-no-storage "n")
    (expect-storage "bad" "wQ==")
    (click (role button :name "Click"))
    (expect-no-storage "n")
    (click (role button :name "Inc"))
    (expect-text (css "#n") "n: 1")
    (expect-storage "n" "AQ==")
    (click (role button :name "Light"))
    (expect-text (css "#theme") "theme: light")
    (expect-storage "theme" "light")
    (storage-changed "theme" "dark")
    (expect-text (css "#theme") "theme: dark")
    (expect-storage "theme" "dark")
    (storage-changed "n" "Bw==")
    (expect-text (css "#n") "n: 7")
    (storage-changed "other" "x")
    (storage-changed "theme")
    (expect-text (css "#note") "note: removed")
    (expect-text (css "#theme") "theme: dark")
    (expect-no-storage "theme")
    (click (role button :name "Light"))
    (expect-storage "theme" "light")
    (reload)
    (expect-text (css "#theme") "theme: light")
    (expect-text (css "#n") "n: 7")
    (expect-text (css "#note") "note: invalid")
    (storage-changed "n" "!!!")
    (expect-text (css "#note") "note: failed")
    (expect-text (css "#n") "n: 7")
    (storage-changed "other" "x")
    (storage-changed "n" "CA==")
    (expect-text (css "#n") "n: 8")
    (expect-text (css "#note") "note: failed")
    (expect-law)))
