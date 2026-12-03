; DF1 (docs/BOINK_CONSOLIDATE.md): `bind:value` over `{#each}` options on Blitz, in either mount
; order. The value names an option other than the first: `#sel` mounts with its options (the JFP
; probe's paint_select and select_use, with select_use's choice as `select-option`), `#late` gets
; its options after its value, and `#gone` loses the option of its value (nothing selected, the
; value "") and gets it back. The web runner joins this spec with row JF1 (4a): Chromium
; selects the first option when the options come after the value.
(test "DF1 select mount order"
  (setup
    (app "tests/blitz/select/mount_tpl/app.roc")
    (hosts blitz))
  (steps
    (expect-value (css "#sel") "b")
    (expect-visible (css "#sel"))
    (expect-text (css "#selm") "b")
    (click (css "#sel"))
    (select-option (css "#sel") "c")
    (expect-text (css "#selm") "c")
    (expect-value (css "#late") "")
    (expect-text (css "#latem") "c")
    (click (css "#load"))
    (expect-value (css "#late") "c")
    (expect-text (css "#latem") "c")
    (expect-value (css "#gone") "b")
    (click (css "#drop"))
    (expect-value (css "#gone") "")
    (expect-text (css "#gonem") "b")
    (click (css "#back"))
    (expect-value (css "#gone") "b")
    (expect-law)))
