; A full store is not a blocked one: a write of a value over the browser's quota gives `Quota`.
(test "a full store gives Quota"
  (setup
    (app "tests/spec/blocked_storage.roc")
    (page "/blocked_storage/")
    (hosts web))
  (steps
    (click (role button :name "Fill"))
    (expect-text (css "#local") "local: store quota")
    (expect-law)))
