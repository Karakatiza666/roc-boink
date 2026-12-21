; LW1 (docs/BOINK_CONSOLIDATE.md): `expect-law` reads the render law once nothing can reply
; to the app (tests/spec/quiet.js): here the task of #slow waits for a real request
; (serve.mjs: /slow answers after 2 s). The law check waits for its reply, so the task has
; ended when the next step reads the running tasks (`app.tasks()`); a runner that read the
; law at once would see the task still running there.
(test "LW1 quiet: expect-law waits for the replies on their way"
  (setup
    (app "examples/await_l3/app.roc")
    (hosts web))
  (steps
    (click (css "#slow"))
    (expect-law)
    (only web (host expect running 0))
    (expect-text (css "#status") "done")
    (expect-text (css "#quote") "[\"late\"]")))
