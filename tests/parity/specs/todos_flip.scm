; tests/parity/todos/todos_flip.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; Blitz runners with the same lines. Step A10 (docs/ANIMATION_DESIGN.md 8.8): the L3 TodoMVC
; (examples/todomvc_l3) has `Html.animate(Anim.flip({}))` on the root of each todo, and the
; template TodoMVC (examples/todomvc) has `animate:flip` on its <li>;
; scripts/parity-web.sh runs this script against both. A remove slides the todos after it up
; to their places (400 ms, Svelte's cubic out). The web half: the Blitz host's L3 todos
; (examples/blitz/todos_l3/todos.roc) has its own script, tests/blitz/m3/todos-flip.scm. The page
; has no stylesheet and the row heights come from the font, so the script reads the motion
; (animations, `expect animating`) and the end (no transform), not the distances.
(test "Parity todos_flip (examples/todomvc_l3)"
  (setup
    (app "examples/todomvc_l3/app.roc")
    (bare)
    (hosts web))
  (steps
    (size 200 300)
    (fill (css ".new-todo") "a")
    (press "Enter")
    (fill (css ".new-todo") "b")
    (press "Enter")
    (fill (css ".new-todo") "c")
    (press "Enter")
    (expect-count (css ".todo-list>li") 3)
    ; Both apps give the same spec text: `Anim.flip({})` of html.Anim (step E6, docs/ANIMATION_ENGINES.md 13.2).
    ; Read on the first todo (parity.mjs's querySelector); a spec locator must match one element.
    (expect-attr (css ".todo-list>li" :nth 0) data-boink-animate "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}")
    ; An add at the end moves no todo.
    (expect-animating false)
    ; A remove of the first todo: the two others slide up.
    (click (css ".todo-list>li:first-child>.view>.destroy"))
    (expect-count (css ".todo-list>li") 2)
    (expect-animating true)
    (expect-animations (css ".todo-list>li:first-child") 1)
    (expect-animations (css ".todo-list>li:last-child") 1)
    (advance 200)
    (expect-animating true)
    (advance 200)
    (expect-animating false)
    (expect-animations (css ".todo-list>li:first-child") 0)
    (expect-css (css ".todo-list>li:first-child") transform "none")
    (expect-css (css ".todo-list>li:last-child") transform "none")
    (expect-law)
    ; A remove of the last todo moves nothing.
    (click (css ".todo-list>li:last-child>.view>.destroy"))
    (expect-count (css ".todo-list>li") 1)
    (expect-animating false)
    (expect-law)))
