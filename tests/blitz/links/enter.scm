; Enter on a focused <a href> on the Blitz host (LK1; Blitz patch 0055): the link is followed as
; by a click, so a handler runs, the URL goes the same way (links.rs: http, https and mailto
; open, anything else is one log line, `#id` scrolls), and a prevented keydown stops it. Any
; modifier, as in Chromium; not Space, and not an <a> with no href. `host expect opened` and
; `host expect link` as in links.scm. A held Enter: blitz-tests `link_keyboard`, links.rs and
; check.py.
(test "Links: Enter on a focused <a href> on the Blitz host"
  (setup
    (app "tests/blitz/links/links.roc")
    (hosts blitz))
  (steps
    (size 480 300)
    ; The schemes that open.
    (press (css "#http") "Enter")
    (only blitz
      (host expect opened "xdg-open" "http://a.example/p?q=1#f")
      (host expect link))
    (expect-focused (css "#http"))
    (press "Tab")
    (expect-focused (css "#https"))
    (press "Enter")
    (only blitz
      (host expect opened "xdg-open" "https://a.example/")
      (host expect link))
    (press (css "#mailto") "Enter")
    (only blitz
      (host expect opened "xdg-open" "mailto:ada@a.example")
      (host expect link))
    (press (css "#tabbed") "Enter")
    (only blitz
      (host expect opened "xdg-open" "https://a.example/")
      (host expect link))
    ; Every press is one click.
    (press "Enter")
    (only blitz
      (host expect opened "xdg-open" "https://a.example/")
      (host expect link))
    ; A fragment scrolls there.
    (focus (css "#fragment"))
    (expect-scroll 0 0)
    (press "Enter")
    (expect-scroll 0 428)
    (only blitz
      (host expect opened)
      (host expect link))
    ; Every other scheme, and a link inside the app: one log line.
    (press (css "#file") "Enter")
    (only blitz
      (host expect opened)
      (host expect link "link not opened: file:///etc/hostname (only http, https and mailto links open)"))
    (press (css "#js-tab") "Enter")
    (only blitz
      (host expect opened)
      (host expect link "link not opened: javascript:alert(1) (only http, https and mailto links open)"))
    (press (css "#custom") "Enter")
    (only blitz
      (host expect opened)
      (host expect link "link not opened: my-app+x.y:run (only http, https and mailto links open)"))
    (press (css "#internal") "Enter")
    (only blitz
      (host expect opened)
      (host expect link "link not opened: /about?x=1#y (the app has no page of that address: change the model in on_click)"))
    ; A handler on the link runs, and the link opens.
    (press (css "#clicks") "Enter")
    (expect-text (css "#clicks") "clicks 1")
    (only blitz
      (host expect opened "xdg-open" "https://a.example/clicks")
      (host expect link))
    ; Any modifier.
    (press "Control+Enter")
    (only blitz (host expect opened "xdg-open" "https://a.example/clicks"))
    (press "Shift+Enter")
    (only blitz (host expect opened "xdg-open" "https://a.example/clicks"))
    (press "Alt+Enter")
    (only blitz (host expect opened "xdg-open" "https://a.example/clicks"))
    (press "Meta+Enter")
    (only blitz (host expect opened "xdg-open" "https://a.example/clicks"))
    (expect-text (css "#clicks") "clicks 5")
    ; Space does nothing, and neither does Enter's keyup alone.
    (press "Space")
    (only blitz
      (host keyup Enter)
      (host expect opened)
      (host expect link))
    (expect-text (css "#clicks") "clicks 5")
    ; An href from the model: the value at the press.
    (press (css "#dyn") "Enter")
    (only blitz
      (host expect opened)
      (host expect link "link not opened: /start (the app has no page of that address: change the model in on_click)"))
    (press (css "#to-https") "Enter")
    (press (css "#dyn") "Enter")
    (only blitz
      (host expect opened "xdg-open" "https://a.example/dyn")
      (host expect link))
    ; No link: an <a> with no href, and a focused element inside a link. A button inside one is
    ; a button: its click reaches the link.
    (press (css "#tabbed-none") "Enter")
    (press "Space")
    (expect-text (css "#clicks") "clicks 5")
    (press (css "#child") "Enter")
    (only blitz
      (host expect opened)
      (host expect link))
    (press (css "#child-button") "Enter")
    (only blitz
      (host expect opened "xdg-open" "https://a.example/parent")
      (host expect link))
    ; A key subscription that prevents Enter's default: no click, so no handler and no URL.
    (click (css "#guard"))
    (expect-text (css "#guard") "Enter is prevented")
    (press (css "#clicks") "Enter")
    (expect-text (css "#said") "Enter")
    (expect-text (css "#clicks") "clicks 5")
    (press (css "#file") "Enter")
    (only blitz
      (host expect opened)
      (host expect link))
    (click (css "#guard"))
    (press (css "#clicks") "Enter")
    (expect-text (css "#clicks") "clicks 6")
    (only blitz
      (host expect opened "xdg-open" "https://a.example/clicks")
      (host expect link))
    (expect-law)))
