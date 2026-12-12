; MC7: storage and picked files answer as the web does (runtime.js). A release and a digest of
; a handle that is not there answer 4; a `num` other than 0 is the session area; a canceled
; task's storage write and removal answer 2 and change nothing (the store keeps "r", and "a"
; is never written); B, which was not canceled, writes. Kinds 74 to 77: bytes round trip as base64
; text, a non-base64 value answers 6, clearing the area removes every key, durable is granted.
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
    (click (role button :name "Bytes"))
    (expect-visible (text "set 200 back 1,2,3,250 text AQID+g== bad 6 missing 7 durable 1 cleared 200 after 7"))
    (expect-no-storage "r")
    (expect-no-storage "bin")
    (expect-law)))
