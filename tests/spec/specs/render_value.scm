; `{@render e}` (RV5, docs/RENDER_VALUE_DESIGN.md H2, H6): views built from data on the web and Blitz
; runners. A chain 32 levels deep and a list of 5,000 elements mount (each claim has the runner's
; time limit), a write of another field leaves them as they are, a write of a name they read mounts
; a new value from data, and the render law holds after each step. The handler and the `javascript:`
; URL of the view's data are left out.
(test "render value: a view from data mounts, a write changes it"
  (setup
    (app "tests/spec/render_value_tpl/app.roc")
    (hosts web blitz))
  (steps
    (expect-count (css "#deep li") 33)
    (expect-count (css "#deep li.leaf") 1)
    (expect-count (css "#wide li") 5000)
    (expect-text (css "#wide li:last-child") "4999")
    (expect-text (css "#moved") "first")
    (expect-count (css "#hlink[href]") 0)
    (expect-law)
    (click (css "#hbtn"))
    (click (css "#inc"))
    (expect-text (css "#n") "1")
    (expect-count (css "#wide li") 5000)
    (expect-text (css "#moved") "first")
    (click (css "#next"))
    (expect-text (css "#moved") "second")
    (click (css "#deeper"))
    (expect-count (css "#deep li") 34)
    (click (css "#fewer"))
    (expect-count (css "#wide li") 4999)
    (expect-law)))
