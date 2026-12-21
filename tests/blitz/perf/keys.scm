; Converted from tests/blitz/perf/keys.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Performance pass, E8 on the Blitz host (docs/BOINK_SIGNALS.md
; 8.1; the web's test is tests/e2e/keys_l3_test.roc): examples/blitz/switch_keys_l3/switch_keys.roc, a
; `View.remount` part and a `View.switch` on a counter. 3000 new keys must not grow the live
; templates, the engine's heap or the live Roc allocations: the remount keeps one template,
; the switch frees the branches no block uses past 16, with their Roc op lists (the adapter's
; `dropLowered`; without it each freed branch keeps its op list until exit). Then each of 2000
; rows has a switch on its own value, and a shift gives each row the value of the next: 2000
; lookups that find a cached branch (a few entries looked at for each), one new compile. The
; render law holds after every step.  The engine frees everything at exit (`freeAllTemplates`
; and the adapter's own lists).
(test "Blitz perf/keys"
  (setup
    (app "examples/blitz/switch_keys_l3/switch_keys.roc")
    (hosts blitz))
  (steps
    (only blitz
      (host exit-heap 0)
      ; A new key remounts the part: the input loses its text. The switch shows the key.
      (host type "#in" "x"))
    (expect-value (css "#in") "x")
    (click (css "#bump"))
    (expect-value (css "#in") "")
    (expect-text (css "#k") "1")
    (expect-text (css "#s") "1")
    ; Warm up (the unused branches the engine keeps, the buffers), then 3000 keys.
    (only blitz
      (host repeat 300 click "#bump")
      (mark "warm")
      (host repeat 1000 click "#bump")
      (host repeat 1000 click "#bump")
      (host repeat 1000 click "#bump")
      ; The allocation gate (tests/blitz/alloc_limits.txt): a new key (the last of the 3000).
      (host allocs bump))
    (expect-text (css "#s") "3301")
    (only blitz
      (delta "warm" tmpls 0 0)
      (delta "warm" roc -64 64)
      (delta "warm" heap -32768 32768))
    ; 2000 rows, each with a switch on its value; a shift: 2000 lookups, one compile.
    (click (css "#rows"))
    (only blitz (host allocs rows))
    (expect-count (css "#list i") 2000)
    (only blitz (mark "rows"))
    (click (css "#shift"))
    (only blitz (host allocs shift))
    (expect-text (css "#list li:last-child i") "2000")
    (only blitz
      (delta "rows" compiles 1 1)
      (delta "rows" probes 0 8000))))
