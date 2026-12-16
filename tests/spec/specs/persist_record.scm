; `<boink:persist>` of a record (RECIPES "Stored settings"): `bind:value` is a path of any type that the
; key's codec carries, here a record with a tag field in `Codec.msgpack` (base64 text in the local
; area). The seeded bytes of the key replace the model's value at mount, a change stores the whole
; record, a reload reads it again, and another window's change puts its record in the model.
(test "<boink:persist>: a record through Codec.msgpack"
  (setup
    (app "tests/spec/persist_tpl/app.roc")
    (hosts web)
    (seed 1))
  (steps
    (expect-text (css "#settings") "settings: light 3")
    (expect-no-storage "settings")
    (click (role button :name "Bigger"))
    (expect-text (css "#settings") "settings: light 4")
    (expect-storage "settings" "gqRzaXplBKV0aGVtZZGlTGlnaHQ=")
    (click (role button :name "Dark"))
    (expect-text (css "#settings") "settings: dark 4")
    (expect-storage "settings" "gqRzaXplBKV0aGVtZZGkRGFyaw==")
    (reload)
    (expect-text (css "#settings") "settings: dark 4")
    (expect-text (css "#note") "note: ")
    (click (role button :name "Bigger"))
    (expect-text (css "#settings") "settings: dark 5")
    (storage-changed "settings" "gqRzaXplCaV0aGVtZZGkRGFyaw==")
    (expect-text (css "#settings") "settings: dark 9")
    (expect-law)))
