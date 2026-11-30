; tests/parity/media/media_mount.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. docs/COLOR_SCHEME_DESIGN.md 8: the media scripts, run
; on the web (tests/e2e/parity.mjs, examples/scheme.roc) and on the desktop
; (scripts/desktop.sh ui, examples/desktop/scheme.roc, the output in NAME.expected). This one:
; the mount value. The host's preference is light and no reduced motion: each subscription
; gives one turn when its node mounts.
(test "Parity media_mount"
  (setup
    (app "examples/scheme.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-text (css "#scheme") "light")
    (expect-text (css "#motion") "no-preference")
    (expect-text (css "#log") "scheme light, motion no-preference")
    (expect-subs 2)
    (expect-law)))
