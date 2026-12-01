; Read sets of item functions that return items, on a template (docs/TEMPLATES_DESIGN.md 5.5,
; RS1): tests/spec/read_sets_tpl. `find_first` and `keep_if` return items, so a hole that shows
; a field of them past the lambda reads the whole list, and a write of `todos[].title` calls
; it; `keep_if(...).len()` reads only `todos.done`. `expect-law` checks that no hole changed
; outside the write set the template states. Web only: the check host applies the read sets.
(test "read sets: find_first and a const of keep_if; a title write"
  (setup
    (app "tests/spec/read_sets_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#first") "A")
    (expect-text (css "#names") "A")
    (expect-text (css "#count") "1")
    (click (css "button" :nth 0))
    (expect-text (css "button" :nth 0) "Z")
    (expect-text (css "#first") "Z")
    (expect-text (css "#names") "Z")
    (expect-text (css "#count") "1")
    (expect-law)))
