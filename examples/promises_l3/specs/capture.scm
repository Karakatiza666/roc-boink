; examples/promises_l3/app.roc (keys.scm says more): replies and a task that hold a part of the model.
; First what tells nothing: a write to the model with no reply that holds it, two parts of the
; model that share a string, a reply that holds a new string built from an item, a reply that
; holds constant data (no refcount, docs 8), a freed item's pointer left past a list's length, an update while those replies wait. Then the deep
; captures, one line each; the path gives the byte offsets of the pointers from the model box
; (Model fields in Roc layout order; a Row is 24 bytes). The replies and the task wait 600 s
; and never run here. One line for each reply, also when it waits during more updates.
(test "promises: replies and a task that hold a part of the model"
  (setup
    (app "examples/promises_l3/app.roc")
    (hosts web))
  (steps
    (click (css "#log"))
    (expect-law)
    (click (css "#share"))
    (expect-law)
    (click (css "#copy"))
    (expect-law)
    (click (css "#constant"))
    (expect-law)
    ; A dropped last item of `log` leaves its pointer in the spare capacity of the list, and
    ; two replies hold the new string in its freed block: past the list's length, so not a part.
    (click (css "#stale"))
    (expect-law)
    (click (css "#log"))
    (expect-law)
    ; One item (row 0); its name is also row 1's, so 2 references are in the model.
    (click (css "#item"))
    (expect-promise "broken promise: model capture: a reply (time) of the \"click\" handler holds a part of the model at depth 2 (path +80 > +0; refcount 3, 2 in the model), so the next write to it copies it. A handler must not capture the model in a reply or a task: the reply gets the model when it runs")
    ; A list in a nested record of an item: groups[0].inner.names.
    (click (css "#nested"))
    (expect-promise "broken promise: model capture: a reply (time) of the \"click\" handler holds a part of the model at depth 2 (path +20 > +0; refcount 2, 1 in the model), so the next write to it copies it. A handler must not capture the model in a reply or a task: the reply gets the model when it runs")
    ; The string of an item: rows[2].name.
    (click (css "#string"))
    (expect-promise "broken promise: model capture: a reply (time) of the \"click\" handler holds a part of the model at depth 2 (path +80 > +48; refcount 2, 1 in the model), so the next write to it copies it. A handler must not capture the model in a reply or a task: the reply gets the model when it runs")
    ; A task that holds the tags of an item: rows[1].tags.
    (click (css "#task"))
    (expect-promise "broken promise: model capture: a reply (task) of the \"click\" handler holds a part of the model at depth 2 (path +80 > +36; refcount 2, 1 in the model), so the next write to it copies it. A handler must not capture the model in a reply or a task: the reply gets the model when it runs")
    (click (css "#log"))
    (expect-law)
    ; A reply that captures the model of the click.
    (click (css "#capture"))
    (expect-promise "broken promise: model capture: a reply (time) of the \"click\" handler holds a part of the model at depth 1 (path +8; refcount 3, 2 in the model), so the next write to it copies it. A handler must not capture the model in a reply or a task: the reply gets the model when it runs")
    (click (css "#log"))
    (expect-law)))
