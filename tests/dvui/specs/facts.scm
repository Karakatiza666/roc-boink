; core `Facts` (kind 158) on DVUI with no window: the cores, and no pointer to lock. A kind of the
; assets, which this host does not have yet, answers 3.
(test "Facts: what the host can do"
  (setup
    (app "tests/dvui/apps/spec_facts.roc" dvui)
    (hosts dvui))
  (steps
    (only dvui (host sim))
    (click (css "#read"))
    (until 20 (expect-text (css "#log") "cores yes lock no audio no; 143 is 3"))
    (expect-law)))
