; MC7: storage and picked files answer as the web does (runtime.js). A release and a digest of
; a handle that is not there answer 4; a `num` other than 0 is the session area; a canceled
; task's storage write and removal answer 2 and change nothing (the store keeps "r", and "a"
; is never written); B, which was not canceled, writes.
(test "Host calls: the answers of the web"
  (setup
    (app "examples/macos/host_calls_tpl/app.roc" macos)
    (local-storage "r" "x"))
  (steps
    (click (role button :name "Probe"))
    (expect-visible (text "release 4 digest 4 session 200 local 7"))
    (click (role button :name "Start A"))
    (advance 50)
    (click (role button :name "Start B"))
    (advance 100)
    (expect-visible (text "b finished"))
    (expect-storage "b" "written")
    (expect-no-storage "a")
    (expect-storage "r" "x")
    (expect-law)))
