# Security

## Reporting a problem

Report a vulnerability privately through GitHub's "Report a vulnerability" (Security tab of
the repository), not in a public issue. Say which package or platform, which version or
commit, and how to reproduce it.

## What the Blitz platform does

- **TLS.** HTTPS and `wss://` use rustls. Certificates are checked against the system's
  roots, or against the Mozilla roots compiled in when the system has none.
  `BOINK_CA_FILE=<pem>` adds certificates to trust. A `BOINK_CA_FILE` that cannot be read is
  reported on standard error, and the other roots are still used. There is no switch that
  turns verification off.
- **No ambient authority is a goal, not a fact.** As on the DVUI platform (below): tasks can
  use the network, standard input and output, files, child processes and the user's desktop
  (`pf.Desktop`), `Io.restrict` narrows an `Io`, and it is not a sandbox.
- **Child processes** get the app's environment and their own process group. Arguments are
  passed as a list (no shell).
- **Page resources.** The page loads images, stylesheets and fonts only from the app's
  embedded assets (`asset:` and relative URLs). Any other URL (http, https, file) is refused
  and not fetched.
- **Files.** `File.write!` replaces a file atomically (a temporary file in the same
  directory, synced, renamed). The app's stored data (`Ctx.storage_set!`) is a JSON file in
  `$XDG_DATA_HOME/<app>/` (`BOINK_APP_NAME` or the executable's name), unencrypted, on the
  user's machine.
- **Limits.** HTTP response bodies (256 MiB, `Io.Request.max_bytes`), WebSocket messages
  (16 MiB by default), file reads (256 MiB, `File.read_max!`), `Process.run!` output (16 MiB)
  and a spawned child's unread output (1 MiB) are bounded.

## What the DVUI platform does

- **TLS.** HTTPS and `wss://` use the `tls-records` package (TLS 1.2 and 1.3, in the host).
  Certificates are checked against the system's CA bundle (`/etc/ssl/certs`), loaded at the
  first TLS connection. `BOINK_CA_FILE=<pem>` adds certificates to trust (a relative path is
  taken from the working directory; a path that cannot be read is reported on standard
  error, and TLS connections then fail). There is no switch that turns verification off.
- **No ambient authority is a goal, not a fact.** An app's tasks can use every host
  operation: the network, standard input and output, files (`pf.File`), child processes
  (`pf.Process`), the clipboard, notifications, opening URLs, environment variables
  (`pf.Desktop`). `Io.restrict` narrows an `Io` before it is handed to library code (a
  denied operation fails without reaching the host), but it is attenuation inside one
  program, not a sandbox: code that holds the full `Io` keeps it. Run untrusted apps in an
  OS sandbox (Flatpak, firejail, bubblewrap).
- **Child processes** get standard input, output and error only (every other file
  descriptor of the app is closed), the app's environment, and their own process group.
  Arguments are passed as a list (no shell), so an argument is never parsed as shell code.
- **Files.** Paths are used as given (no `~` expansion, symlinks followed). `File.write!`
  replaces a file atomically (a temporary file in the same directory, synced, renamed).
- **The log and crash files** (`$XDG_STATE_HOME/<app>/`) hold the host's error lines, task
  paths and error values (`Str.inspect` of the error), which can contain data the app
  handled. They stay on the user's machine; nothing is sent anywhere.
- **Limits.** HTTP response bodies are bounded (256 MiB, `Io.Request.max_bytes`), WebSocket
  messages (16 MiB by default), file reads (256 MiB, `File.read_max!`), `Process.run!`
  output (16 MiB), and a spawned child's unread output (1 MiB; the child then blocks).

## What the web platform does

The block platform runs in the browser's sandbox: its effects are the browser's (`fetch`,
timers, the DOM), with the browser's same-origin rules.

## What the framework guarantees

The full list, place by place, is the XSS table of [docs/RECIPES.md](docs/RECIPES.md#xss).

- The text of a `style` or `script` element never ends the element: a text that would
  (`</style` or `</script`, the element's own name, in any case, or `<!--` in a `script`) is
  not written, from the view or the model, in `Html.render` and on every host. Void and raw
  text elements go by the tag in any case (`STYLE`, `BR`), in HTML only: in `svg` and `math`
  the text of `style` and `script` is escaped like any other text.

## What stays with the author

- The text of a `style` or `script` element is code: CSS can cover the page, read attribute
  values through selectors and request any URL; a script runs. Never put request data in it.
