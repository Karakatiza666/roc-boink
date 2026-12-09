; An `advance` on the DVUI walk runs a task that a frame's handler wakes (WK1b): the timer
; (`ctx.after!`) shows an entry with the focus, DVUI focuses it in a frame of the step, the
; entry's focus handler writes there, and the task node "watch" (`io.when!`) wakes on that
; write and writes "done" with no wait. The step runs the tasks, then the frames that walk
; their writes, then the checks; `expect-visible` reads the walk's layout, so the "done" label
; must be walked by the step's end. The setup's `seed` line ends the same way: the task node
; "boot" writes at once when it starts, and the first step finds its label walked.
(test "Advance: a task a frame's handler wakes writes before the step ends"
  (setup
    (app "tests/dvui/apps/spec_advance.roc" dvui)
    (seed 3)
    (file "notes.txt" "text/plain" "one")
    (hosts dvui-walk))
  (steps
    (expect-visible (css "#booted"))
    (expect-text (css "#state") "focused false done false")
    (expect-count (css "#done") 0)
    (click (role button :name "Later"))
    (advance 500)
    (expect-text (css "#state") "focused true done true")
    (expect-visible (css "#done"))
    (expect-law)))
