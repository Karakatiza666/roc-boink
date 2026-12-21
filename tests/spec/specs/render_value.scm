; `{@render e}` (RV5, docs/RENDER_VALUE_DESIGN.md H2, H6): views built from data on the web and Blitz
; runners. A chain 32 levels deep and a list of 5,000 elements mount (each claim has the runner's
; time limit), a write of another field leaves them as they are, a write of a name they read mounts
; a new value from data, and the render law holds after each step. The handler of the view's data is
; left out. (Its `javascript:` URL is refused at the web's mount: examples/hydrate_value_l3/specs
; hydr_value_stateless.scm. Blitz keeps the attribute and refuses the link at its click, links.rs.) A value whose key holds a list and a heap string of the model
; (`card(title, names)`) keeps the law at its mount and after a write of each (the key and the view
; from data are allowed holders of a part of the model, D7).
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
    (expect-law)
    (expect-count (css "#card li") 3)
    (click (css "#add"))
    (expect-count (css "#card li") 4)
    (expect-text (css "#card li:last-child") "added")
    (expect-law)
    (click (css "#retitle"))
    (expect-text (css "#card h2") "title title title title title title title title !")
    (expect-law)))
