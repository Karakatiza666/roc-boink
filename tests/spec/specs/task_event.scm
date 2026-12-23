; A handler of an event with the name "task" is a handler, not a task node: the check of a capture
; tells its reply (tests/spec/task_event). `dispatch` fires the event. Web only.
(test "promises: a reply of a handler of the event task holds a part of the model"
  (setup
    (app "tests/spec/task_event/app.roc")
    (hosts web))
  (steps
    (click (css "#long"))
    (expect-law)
    (only web (dispatch (css "#go") task ""))
    (expect-promise "broken promise: model capture: a reply (time) of the \"task\" handler holds a part of the model at depth 1 (path +8; refcount 2, 1 in the model), so the next write to it copies it. A handler must not capture the model in a reply or a task: the reply gets the model when it runs")
    (click (css "#bump"))
    (expect-text (css "#n") "1")
    (expect-law)))
