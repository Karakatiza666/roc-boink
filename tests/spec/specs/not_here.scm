; A host call of a kind that the host has no service for answers 3, in a task, on the Blitz,
; DVUI and macOS hosts (core reads it as `NotHere`), never 0. scripts/web-apis.sh `not-here`
; has the web.
(test "Not here: a kind with no service answers 3 in a task"
  (setup
    (app "tests/spec/not_here.roc")
    (app "tests/dvui/apps/spec_not_here.roc" dvui)
    (app "tests/spec/not_here_macos.roc" macos)
    (hosts blitz dvui macos)
    (seed 1))
  (steps
    (click (role button :name "Call"))
    (expect-text (css "#answers") "189:3 179:3 245:3 39:3 241:3")
    (expect-law)))
