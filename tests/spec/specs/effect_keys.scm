; The derived key of `<boink:effect>` (EF2, docs/EFFECT_DESIGN.md 4.2, 10): the search reads
; `query` and `lang`, so a write of either one alone cancels the task and starts it again; a
; write that leaves both equal does nothing. The load reads `feed.url`, so a write of
; `feed.items` does not start it again, and a write of `feed.url` does (tests/spec/effect_keys_tpl). Web only.
(test "effect keys: a write of what the task reads starts it again"
  (setup
    (app "tests/spec/effect_keys_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#seen") "a en")
    (expect-text (css "#starts") "1")
    (expect-text (css "#ends") "0")
    (expect-text (css "#loads") "1")
    (click (css "#lang"))
    (expect-text (css "#seen") "a fr")
    (expect-text (css "#starts") "2")
    (expect-text (css "#ends") "1")
    (expect-law)
    (click (css "#lang"))
    (click (css "#query"))
    (expect-text (css "#seen") "aq fr")
    (expect-text (css "#starts") "3")
    (expect-text (css "#ends") "2")
    (expect-law)
    (click (css "#items"))
    (expect-text (css "#count") "1")
    (expect-text (css "#loads") "1")
    (click (css "#url"))
    (expect-text (css "#loads") "2")
    (expect-law)))
