; Links on the Blitz host (DF5): a click on an <a href> opens http, https and mailto URLs with
; the OS opener, matched on the parsed scheme; any other scheme, and a link inside the app
; (there is no page to go to), starts nothing and gives one log line. And the OS tools (OP2):
; a text of the app is one argument, never an option; a target with a leading `-` starts
; nothing; `Desktop.open!` takes any scheme. The spec host starts no tool: `host expect opened
; ARG...` is the arguments of the one tool started since the last such check (none: nothing
; was), `host expect link LINE` the one line reported since the last (none: nothing was).
(test "Links: the schemes an <a href> opens on the Blitz host"
  (setup
    (app "tests/blitz/links/links.roc")
    (hosts blitz))
  (steps
    (size 480 900)
    ; The three schemes that open, in their spellings: the opener gets the parsed URL.
    (click (css "#http"))
    (only blitz
      (host expect opened "xdg-open" "http://a.example/p?q=1#f")
      (host expect link))
    (click (css "#https"))
    (only blitz
      (host expect opened "xdg-open" "https://a.example/")
      (host expect link))
    (click (css "#mailto"))
    (only blitz
      (host expect opened "xdg-open" "mailto:ada@a.example")
      (host expect link))
    (click (css "#upper"))
    (only blitz
      (host expect opened "xdg-open" "https://a.example/X")
      (host expect link))
    (click (css "#tabbed"))
    (only blitz
      (host expect opened "xdg-open" "https://a.example/")
      (host expect link))
    (click (css "#shell"))
    (only blitz
      (host expect opened "xdg-open" "https://a.example/$(touch%20x);%60touch%20y%60")
      (host expect link))
    (click (css "#inner"))
    (only blitz
      (host expect opened "xdg-open" "https://a.example/outer")
      (host expect link))
    ; Every other scheme is refused.
    (click (css "#file"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: file:///etc/hostname (only http, https and mailto links open)"))
    (click (css "#js"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: javascript:alert(1) (only http, https and mailto links open)"))
    (click (css "#js-tab"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: javascript:alert(1) (only http, https and mailto links open)"))
    (click (css "#smb"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: smb://host/share (only http, https and mailto links open)"))
    (click (css "#ms"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: ms-settings:display (only http, https and mailto links open)"))
    (click (css "#tel"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: tel:1 (only http, https and mailto links open)"))
    (click (css "#data"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: data:text/html,a (only http, https and mailto links open)"))
    (click (css "#vbscript"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: vbscript:a (only http, https and mailto links open)"))
    (click (css "#ftp"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: ftp://a.example/ (only http, https and mailto links open)"))
    (click (css "#custom"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: my-app+x.y:run (only http, https and mailto links open)"))
    ; A link inside the app, a leading `-` too: nothing to go to. A fragment scrolls.
    (click (css "#option"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: /--help (the app has no page of that address: change the model in on_click)"))
    (click (css "#internal"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: /about?x=1#y (the app has no page of that address: change the model in on_click)"))
    (click (css "#asset"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: asset:logo.png (the app has no page of that address: change the model in on_click)"))
    (click (css "#fragment"))
    (only blitz
      (host expect opened)
      (host expect link))
    (click (css "#none"))
    (only blitz
      (host expect opened)
      (host expect link))
    ; A handler on the link runs, and the link opens (as on the web).
    (click (css "#clicks"))
    (expect-text (css "#clicks") "clicks 1")
    (only blitz
      (host expect opened "xdg-open" "https://a.example/clicks")
      (host expect link))
    ; An href from the model: the check is at the click, on the value then. The refused URL
    ; stays in the attribute.
    (click (css "#dyn"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: /start (the app has no page of that address: change the model in on_click)"))
    (click (css "#to-https"))
    (click (css "#dyn"))
    (only blitz
      (host expect opened "xdg-open" "https://a.example/dyn")
      (host expect link))
    (click (css "#to-js"))
    (click (css "#dyn"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: javascript:dyn (only http, https and mailto links open)"))
    (expect-attr (css "#dyn") href "javascript:dyn")
    ; `Desktop.open!`: any scheme, never an option. `Desktop.notify!`: after `--`.
    (click (css "#open"))
    (until 2000 (expect-text (css "#said") "open ok"))
    (only blitz (host expect opened "xdg-open" "my-app:x;$(y)"))
    (click (css "#open-option"))
    (until 2000 (expect-text (css "#said") "open failed: a target with a leading - is not opened (xdg-open reads it as an option)"))
    (only blitz (host expect opened))
    (click (css "#notify"))
    (until 2000 (expect-text (css "#said") "notify ok"))
    (only blitz
      (host expect opened "notify-send" "--" "--help" "-b")
      (host expect link))
    ; An href the URL parser refuses (LK2): nothing opens, and one line says it was not parsed.
    (click (css "#bad"))
    (only blitz
      (host expect opened)
      (host expect link "link not opened: https:// (the address could not be parsed)"))
    (expect-law)))
