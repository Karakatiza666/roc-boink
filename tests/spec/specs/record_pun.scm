; A record pun of a template name on the right side of a handler write (PN1,
; tests/spec/record_pun_tpl): `{ zz: 1.U64, q }` names the field `q` and its value, for a snippet
; parameter that is a path, a field and an item. Before, boink wrote the read in place of the
; name (`{ zz: 1.U64, $boink_m.draft }`) and Roc rejected the app. Web only.
(test "record pun: a pun in a handler write names the field and its value"
  (setup
    (app "tests/spec/record_pun_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css ".t1") "d")
    (click (css ".w1"))
    (expect-law)
    (expect-text (css ".t1") "d?")
    (click (css ".w2"))
    (expect-law)
    (expect-text (css ".t2") "sbsa")
    (click (css ".w3"))
    (expect-law)
    (expect-text (css ".t3") "n1d?d?")))
