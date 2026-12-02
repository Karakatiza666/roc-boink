; The names of the generated code start with `boink_` (GN1): tests/spec/gen_names_tpl. `m`, `env`,
; `d`, `ev`, and in a component `scope` and `props`, are the user's names: a field, a `<script>`
; definition, an item, a `{@const}`, a snippet parameter, a lambda parameter, a `match` pattern, a
; `for` pattern and a handler parameter. Before GN1, a lambda `|m|` or a `match` arm `Ok(m)` in a hole
; shadowed the model parameter `m` of the generated hole functions.
(test "generated names: the user's m, env, d, ev, scope and props"
  (setup
    (app "tests/spec/gen_names_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css ".lambda") "a,b")
    (expect-text (css ".match") "a")
    (expect-text (css ".for") "ab")
    (expect-text (css ".field") "D")
    (expect-text (css ".script") "E")
    (expect-text (css ".item[title='a']") "1")
    (expect-text (css ".item[title='b']") "2")
    (expect-text (css ".const") "D!")
    (expect-text (css ".snippet") "pD")
    (expect-text (css ".scope[title='x']") "xx,yx")
    (expect-text (css ".scope[title='y']") "xy,yy")
    (expect-text (css ".props") "2")
    (click (css ".handler"))
    (expect-law)
    (expect-text (css ".log") "h")
    (click (css ".loop"))
    (expect-text (css ".log") "hab")
    (click (css ".kidev"))
    (expect-law)
    (expect-text (css ".kidlog") "k")))
