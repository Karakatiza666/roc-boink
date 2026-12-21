; Converted from tests/blitz/m3/counter.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: the DVUI window counter intents
; (tests/dvui/window/counter.txt) on a real Blitz document (examples/blitz/counter_l3/counter.roc):
; clicks, the count, the law; a rect and a pixel golden.
(test "Blitz m3/counter"
  (setup
    (app "examples/blitz/counter_l3/counter.roc")
    (hosts blitz))
  (steps
    (size 240 120)
    (expect-text (css "#count") "0")
    (click (css "#increment"))
    (click (css "#increment"))
    (click (css "#decrement"))
    (expect-text (css "#count") "1")
    (click (css "#decrement"))
    (click (css "#decrement"))
    (click (css "#decrement"))
    (expect-text (css "#count") "-2")
    (expect-count (css "button") 2)
    (only blitz
      (host expect rects "tests/blitz/m3/goldens/counter.rects")
      (host expect pixels "tests/blitz/m3/goldens/counter.png"))
    (click (css "#increment"))
    (expect-text (css "#count") "-1")
    (expect-law)))
