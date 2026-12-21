; A failing spec, kept for its golden (hydr_check_repairs.verdict): a matching page has no repair,
; so `expect-repairs 1` fails. It kills a runner whose `expect-repairs` ignores its count
; (scripts/spec-web.sh, JF3).
(test "hydration: expect-repairs fails on another count"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (only web (host release-boot))
    (only web (host expect-repairs 1))))
