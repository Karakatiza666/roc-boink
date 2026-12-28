; core Saves (kind 159) on tests/spec/saves.roc: read, write, list, remove, a refused name, and a
; value that is there after a reload. tests/e2e/saves_web.mjs holds the rest of the web host: broken
; writes, a full quota, two tabs and a browser without storage. A length above 0 writes that many
; copies of the first byte of the value.
(test "Saves: write, read, list and remove, and a value over a reload"
  (setup
    (app "tests/spec/saves.roc")
    (hosts web blitz))
  (steps
    (fill (css "#name") "slot")
    (click (role button :name "Read"))
    (until 10000 (expect-text (css "#out") "missing"))
    (fill (css "#value") "k")
    (fill (css "#size") "10485760")
    (click (role button :name "Write"))
    (until 10000 (expect-text (css "#out") "written"))
    (reload)
    (fill (css "#name") "slot")
    (click (role button :name "Read"))
    (until 10000 (expect-text (css "#out") "read 10485760 x k"))
    (fill (css "#value") "hello")
    (click (role button :name "Write"))
    (until 10000 (expect-text (css "#out") "written"))
    (click (role button :name "Read"))
    (until 10000 (expect-text (css "#out") "read hello"))
    (click (role button :name "List"))
    (until 10000 (expect-text (css "#out") "list: slot 5 now"))
    (fill (css "#name") "a/b")
    (click (role button :name "Write"))
    (until 10000 (expect-text (css "#out") "failed core.Saves: a name is 1 to 100 characters, without a slash, backslash, tab or line break"))
    (fill (css "#name") "slot")
    (click (role button :name "Remove"))
    (until 10000 (expect-text (css "#out") "removed"))
    (click (role button :name "Read"))
    (until 10000 (expect-text (css "#out") "missing"))
    (click (role button :name "List"))
    (until 10000 (expect-text (css "#out") "list: "))
    (expect-law)))
