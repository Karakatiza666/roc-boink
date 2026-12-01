; Converted from tests/blitz/m3/debounce.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: a debounced task in real time on a real Blitz
; document (keys.roc), the DVUI search intent (tests/dvui/sched/search.txt): every key
; restarts the keyed task (`on_input_latest`), so only the last query's 150 ms sleep ends and
; writes; `until` runs the loop until it has.
(test "Blitz m3/debounce"
  (setup
    (app "tests/blitz/m3/keys.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#q" "ro"))
    (expect-text (css "#results") "searching (0 done)")
    (only blitz (host type "#q" "c"))
    (until 3000 (expect-text (css "#results") "results for roc (1 done)"))
    (wait 300)
    (expect-text (css "#results") "results for roc (1 done)")
    (only blitz (host type "#q" "k"))
    (until 3000 (expect-text (css "#results") "results for rock (2 done)"))
    (expect-law)))
