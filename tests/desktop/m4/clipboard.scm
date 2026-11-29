; Converted from tests/desktop/m4/clipboard.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M4: copy, cut and paste in text fields on a real
; Blitz document (forms.roc) go through the host's clipboard (`ShellProvider`): headless it is
; the app's own in-memory clipboard (never the user's), the same one `Clipboard.text!` and
; `Clipboard.set_text!` use; in a window it is the system's. `clipboard "t"` puts text on it,
; `expect clipboard "t"` reads it.
(test "Desktop m4/clipboard"
  (setup
    (app "tests/desktop/m3/forms.roc")
    (hosts desktop))
  (steps
    (only desktop (host type "#email" "copy me"))
    (press "Control+a")
    (press "Control+c")
    (only desktop (host expect clipboard "copy me"))
    (expect-value (css "#email") "copy me")
    ; A paste is an `input` with the whole value, at the caret (#name's model upper-cases it).
    (only desktop (host focus "#name"))
    (press "Control+v")
    (expect-value (css "#name") "COPY ME")
    (expect-text (css "#greet") "hello COPY ME")
    ; Text put on the clipboard by the host (as another app would) pastes too.
    (only desktop
      (host clipboard "from the host")
      (host focus "#email"))
    (press "Control+a")
    (press "Control+v")
    (expect-value (css "#email") "from the host")
    ; A cut removes the selection and puts it on the clipboard.
    (press "Shift+Home")
    (press "Control+x")
    (expect-value (css "#email") "")
    (only desktop (host expect clipboard "from the host"))
    (press "Control+v")
    (press "Control+v")
    (expect-value (css "#email") "from the hostfrom the host")))
