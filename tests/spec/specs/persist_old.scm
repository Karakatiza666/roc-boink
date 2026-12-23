; `<boink:persist>` of a record with absent optional fields, stored by boink 0.0.7: its map header
; counts every declared field (here 84: 4 fields, 2 written), and 0.0.8 still reads it. The seeded
; bytes restore the record; the restored value is a change of the model, so it is stored again at
; once in the shortest form (82), as is each later write. A change from another window in the 0.0.7
; form (84 with `tip`) is read too.
(test "<boink:persist>: a record stored by 0.0.7 restores"
  (setup
    (app "tests/spec/persist_tpl/app.roc")
    (hosts web)
    (seed 1)
    (local-storage "settings" "hKRzaXplB6V0aGVtZZGkRGFyaw=="))
  (steps
    (expect-text (css "#settings") "settings: dark 7")
    (expect-text (css "#note") "note: ")
    (expect-storage "settings" "gqRzaXplB6V0aGVtZZGkRGFyaw==")
    (click (role button :name "Bigger"))
    (expect-text (css "#settings") "settings: dark 8")
    (expect-storage "settings" "gqRzaXplCKV0aGVtZZGkRGFyaw==")
    (reload)
    (expect-text (css "#settings") "settings: dark 8")
    (storage-changed "settings" "hKRzaXplCaV0aGVtZZGkRGFya6N0aXAC")
    (expect-text (css "#settings") "settings: dark 9 tip 2")
    (click (role button :name "Bigger"))
    (expect-storage "settings" "g6RzaXplCqV0aGVtZZGkRGFya6N0aXAC")
    (expect-law)))
