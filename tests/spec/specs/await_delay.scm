; `{#await}` `delay={150}` (RT14, docs/TEMPLATES_DESIGN.md 4.3) on the web, Blitz, DVUI and
; macOS runners, one golden. A settle in the delay shows its part with no pending part; a
; pending part that shows stays at least 150 ms, also when the task ends sooner; a restart
; keeps the old part in the delay; a hidden await (a canceled task) shows nothing. The task
; sleeps 100 ms ("fast") or 200 ms ("slow"); the await shows from the app start, which does not
; hydrate, so the start gets the delay too (a hydration shows the pending part at once: the
; engine unit tests, engine_await_test.zig). Twins: tests/spec/await_delay_tpl (web and
; Blitz), tests/boink/target_dvui_await_delay (DVUI), tests/boink/target_macos_await_delay
; (macOS). Mutants (scripts/spec-web.sh): no minimum, and no delay on a restart.
(test "await delay: no pending flash on a fast load, a pending part shows at least the delay, a restart keeps the old part"
  (setup
    (app "tests/spec/await_delay_tpl/app.roc")
    (app "tests/boink/target_dvui_await_delay/app.roc" dvui)
    (app "tests/boink/target_macos_await_delay/app.roc" macos)
    (seed 1)
    (hosts web blitz dvui macos))
  (steps
    ; The app start (no hydration): nothing in the delay; the settle at 100 ms shows the part, no
    ; pending part.
    (expect-count (text "Searching") 0)
    (advance 99)
    (expect-count (text "Searching") 0)
    (expect-count (text "result 0") 0)
    (advance 1)
    (expect-count (text "result 0") 1)
    (expect-count (text "Searching") 0)
    (advance 200)
    (expect-count (text "Searching") 0)
    ; A slow restart: the old part stays for 150 ms; the pending part shows from 150 to 300 ms,
    ; though the task ends at 200 ms.
    (click (role button :name "slow"))
    (expect-count (text "result 0") 1)
    (expect-law)
    (advance 149)
    (expect-count (text "result 0") 1)
    (expect-count (text "Searching") 0)
    (advance 1)
    (expect-count (text "Searching") 1)
    (expect-count (text "result 0") 0)
    (advance 50)
    (expect-count (text "Searching") 1)
    (advance 99)
    (expect-count (text "Searching") 1)
    (advance 1)
    (expect-count (text "result 1") 1)
    (expect-count (text "Searching") 0)
    ; A fast restart: the old results stay at 50 ms, the new ones come at 100 ms.
    (click (role button :name "fast"))
    (advance 50)
    (expect-count (text "result 1") 1)
    (expect-count (text "Searching") 0)
    (advance 50)
    (expect-count (text "result 2") 1)
    (expect-count (text "Searching") 0)
    ; A cancel: hidden in the delay, the await and its task go; nothing shows later.
    (click (role button :name "slow"))
    (advance 50)
    (click (role button :name "toggle"))
    (expect-count (text "result 2") 0)
    (advance 400)
    (expect-count (text "Searching") 0)
    (expect-count (text "result 3") 0)
    (expect-law)))
