; The default key of an `{#await}` (AK1, docs/TEMPLATES_DESIGN.md 4.3): a task that reads a field
; through a snippet argument (a path, a path passed on, not a path), a `{@const}`, an item field
; or a state field of a component has that value in its key, so a write of the field starts the
; task again and the part shows the new value. Web only.
(test "await keys: a write of what the task reads starts it again"
  (setup
    (app "tests/spec/await_keys_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css ".k1 p") "d")
    (expect-text (css ".k2 p") "sb")
    (expect-text (css ".k3 p") "d")
    (expect-text (css ".k4 p") "d!")
    (expect-text (css ".k5 p") "d?")
    (expect-text (css ".k6 p") "sb+")
    (expect-text (css ".k7 p") "n1")
    (expect-text (css ".k8 p") "cb")
    (click (css "#w"))
    (expect-law)
    (expect-text (css ".k1 p") "e")
    (expect-text (css ".k2 p") "sc")
    (expect-text (css ".k3 p") "e")
    (expect-text (css ".k4 p") "e!")
    (expect-text (css ".k5 p") "e?")
    (expect-text (css ".k6 p") "sc+")
    (expect-text (css ".k8 p") "cc")
    (click (css ".w7"))
    (expect-law)
    (expect-text (css ".k7 p") "m7")))
