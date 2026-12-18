; ST9: `<boink:persist>` on the macOS platform. The key "a" is seeded: the node reads it at mount
; (the model's "" is replaced) and writes nothing for it; "b" is missing, so nothing is written
; for it either. A change of the model is stored. Another process's write of the defaults
; (UserDefaults.didChangeNotification, a release host) is checked by the releases job
; (scripts/macos-release.sh sync); a test host keeps its own store and never reads the defaults.
(test "Sync: persist reads at mount and stores after a change"
  (setup
    (app "examples/macos/sync_tpl/app.roc" macos)
    (local-storage "a" "seed"))
  (steps
    (expect-visible (text "a: seed"))
    (expect-storage "a" "seed")
    (expect-no-storage "b")
    (click (role button :name "Set b"))
    (expect-visible (text "b: two"))
    (expect-storage "b" "two")
    (click (role button :name "Set a"))
    (expect-storage "a" "one")
    (expect-visible (text "a: one"))
    (expect-law)))
