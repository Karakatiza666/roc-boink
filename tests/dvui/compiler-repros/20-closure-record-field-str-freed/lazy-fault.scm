(test "l" (setup (app "tests/spec/lazy/app.roc")) (steps
 (scroll (css "#box") 3 7) (expect-count (css "#box .row") 7)))
