; A spec whose `(hosts ...)` names native (docs/BOINK_SPECS.md 6.6, 6.11): the native runner
; runs it (platforms/spec/run.sh skips only on Emit.driver's skip line), the web runner too;
; the Blitz and DVUI drivers print one skip line. spec-native's mutant that skips every
; spec with a `(hosts ...)` fails here.
(test "hosts: a spec for native and web"
  (setup
    (app "examples/counter_l3/app.roc")
    (hosts native web))
  (steps
    (click (role button :name "+"))
    (expect-text (css "div") "+1-")
    (expect-law)))
