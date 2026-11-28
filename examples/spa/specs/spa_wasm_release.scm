; The served app.wasm is the release flavor (DP3). A wasm's export names are plain bytes in
; its export section, so the body shows which host it was built on: both hosts export
; `dispatch` (the check that this is a Boink wasm and the body is read), and only the check
; host exports its debug check, `debug_on` and `debug_report` (runtime.js calls
; `x.debug_on?.()` with `check: true`). A check wasm staged by mistake has both names.
(test "spa release: app.wasm is the release wasm"
  (setup
    (page "/")
    (hosts web))
  (steps
    (expect-status "/app.wasm" 200)
    (expect-body-has "/app.wasm" "dispatch")
    (expect-body-lacks "/app.wasm" "debug_on")
    (expect-body-lacks "/app.wasm" "debug_report")
    (expect-text (css "#path") "/")))
