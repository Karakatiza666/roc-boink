# Boink for VS Code

Language support for [Boink](https://github.com/Karakatiza666/roc-boink) `.boink` templates: HTML with Roc holes, `<script lang="roc">` blocks and `{#block}`s.

## Features

- **Syntax highlighting** of HTML, Roc holes and scripts, blocks, directives and `<style>` CSS.
- **Diagnostics** as you type, and a `roc check` of the app when you save.
- **Completion** (triggered by `{ . < # : / @`; in a start tag on a native target it offers the attributes of the element), **hover** and **go to definition**, from the boink language server (`boink lsp`).
- **Outline, breadcrumbs and Go to Symbol in Editor** (`Ctrl+Shift+O`): the top-level definitions and types of each `<script lang="roc">` block, `{#snippet}`s, and `{#each}`/`{#if}`/... blocks with their nesting.
- **Folding** of elements, `<script>`/`<style>`, comments and `{#block}`...`{:else}`...`{/block}`.
- **A managed boink**: the extension downloads the boink CLI for your machine from the Boink GitHub releases, checks it and keeps it up to date.
- A status bar item for `.boink` editors with the boink version and the server state (starting, running, error); click it for the output.

## Install

From the VSIX of a Boink [release](https://github.com/Karakatiza666/roc-boink/releases) (the extension has the version of the Boink release it ships with):

```sh
code --install-extension boink-vscode-0.0.10.vsix
```

or in VS Code: Extensions view → `...` → **Install from VSIX...**.

## Commands

| Command | |
|---|---|
| Boink: Restart Language Server | stops and starts `boink lsp` |
| Boink: Check for boink Updates | looks for a newer boink release and installs it |
| Boink: Show Output | the "Boink" output channel (server log and extension messages) |
| Boink: Show boink Binary Info | which boink runs, its version, where it comes from |

## Settings

| Setting | Default | |
|---|---|---|
| `boink.path` | `""` | Path of a boink executable. When set, it is used as is and nothing is downloaded. `~` is your home directory. |
| `boink.version` | `""` | The boink release to use. Empty: the extension's own version, the Boink release it ships with. `"latest"`: the newest release with a boink for your machine, checked for updates once a day. A release tag such as `"0.0.2"`: that release. |
| `boink.download.enabled` | `true` | Download boink from GitHub releases. When off, boink comes from `PATH`. |
| `boink.releaseRepo` | `"Karakatiza666/roc-boink"` | The GitHub repository (`owner/name`) of the releases. |
| `boink.roc.path` | `""` | Path of `roc` for the check on save. Empty: the server's default (`roc` on `PATH`). |
| `boink.lsp.debounceMs` | server default | Delay before diagnostics are computed after an edit, in ms. |
| `boink.lsp.checkTimeoutMs` | server default | Time limit of the `roc check` on save, in ms. |
| `boink.trace.server` | `"off"` | Trace the LSP messages in the output (`messages`, `verbose`). |

A change of any of these (except the trace) restarts the language server.

## How boink is found

1. **`boink.path`**, when set. It is never replaced or updated.
2. **The managed boink**, when `boink.download.enabled` is on. The extension reads the releases of `boink.releaseRepo` from the GitHub API and takes the release `boink.version` names: by default the extension's own version, with `"latest"` the newest release whose `manifest.json` lists a boink archive for your machine. It downloads the archive `boink-VERSION-TARGET.tar.gz` that the manifest's `tool` row names, checks its size and SHA-256 against the manifest, and installs `bin/boink` byte for byte (the ad-hoc signature of the macOS binary stays intact) into the extension's global storage:
   - Linux: `~/.config/Code/User/globalStorage/karakatiza666.boink/boink/<version>/bin/boink`
   - macOS: `~/Library/Application Support/Code/User/globalStorage/karakatiza666.boink/boink/<version>/bin/boink`
   - Windows: `%APPDATA%\Code\User\globalStorage\karakatiza666.boink\boink\<version>\bin\boink.exe`

   The current and the previous version are kept. A version that is installed starts at once without the network. Only with `"latest"` does the extension look for a newer release in the background, at most once a day, and offer **Update now / Later**; an update restarts the server.
3. **`boink` on `PATH`**, when neither of the above gives a boink.

Release archives exist for x86_64 and aarch64 Linux, x86_64 Windows and aarch64 macOS. On other machines, build boink and set `boink.path`. Releases before 0.0.2 have no boink archives; for those, set `boink.path` or put boink on `PATH`.

If boink cannot be found (for example offline with nothing installed), a message offers **Set boink.path** and **Retry**.

## Compatibility

The extension has the version of the Boink release it ships with, and by default runs the boink of that release. It talks to boink only through the Language Server Protocol, so another boink with `boink lsp` (`boink.path`, `"latest"`, a pinned tag) works with it too.

## Known gaps

- Downloads do not use VS Code's `http.proxy` setting; behind a proxy, set `boink.path`.
- GitHub API requests are unauthenticated (60 an hour per IP address); the update check runs at most once a day.
- The version of a boink from `boink.path` or `PATH` shows as "unknown", since boink has no version flag.
- No formatting: the boink language server has none.

## Licence

UPL-1.0, the licence of the Boink repository (`LICENSE` at its root; `npm run package` copies it into the VSIX).

## Development

In `editors/vscode` of the Boink repository: `npm ci`, then `npm run check` (types), `npm test` (unit tests, the managed boink against a local server), `scripts/test-grammar.sh` (the grammars, over the tests and the repository's `examples/`) and `npm run package` (a VSIX). `scripts/ci.sh --only vscode` runs all of these, and `scripts/release-vscode.sh VERSION OUT` makes the release VSIX.
