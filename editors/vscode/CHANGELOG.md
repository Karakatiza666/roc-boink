# Changelog

The extension has the version of the Boink release it ships with; the repository's CHANGELOG.md has the changes of each release.

## 0.0.10

- Part of Boink 0.0.10 (`boink-vscode-0.0.10.vsix`). The grammars take a `class:` name with `:` and `/` and highlight the path of an import, and the outline and type names work in an indented script.

## 0.0.9

- Part of Boink 0.0.9 (`boink-vscode-0.0.9.vsix`); no changes to the extension since 0.0.8.

## 0.0.8

- Part of Boink 0.0.8 (`boink-vscode-0.0.8.vsix`). Highlighting of `{@load}`, the outline names `<script public>` and load lines. The language server of Boink 0.0.8 knows loads and `<boink:effect>`.

## 0.0.7

- Part of Boink 0.0.7 (`boink-vscode-0.0.7.vsix`); no changes to the extension since 0.0.6. The language server of Boink 0.0.7 knows `{@render}`, typed snippet parameters and recursive snippets.

## 0.0.6

- Part of Boink 0.0.6 (`boink-vscode-0.0.6.vsix`); no changes to the extension since 0.0.5. The language server of Boink 0.0.6 completes the attributes of native elements.

## 0.0.5

- Part of Boink 0.0.5 (`boink-vscode-0.0.5.vsix`). The TextMate grammar highlights the lazy `{#each}` (`lazy`, `lazy={{...}}`, `onrange={...}`) and tuple and record patterns in `{#each}`; the `window` option is gone.

## 0.0.4

- Part of Boink 0.0.4 (`boink-vscode-0.0.4.vsix`); no changes to the extension since 0.0.3.

## 0.0.3

- Part of Boink 0.0.3 (`boink-vscode-0.0.3.vsix`); no changes to the extension since 0.0.2.

## 0.0.2

- The first release, as part of Boink 0.0.2 (`boink-vscode-0.0.2.vsix`).
- `boink.version` is empty by default: the boink of the extension's own version. `"latest"` (the newest release, with the daily update check) and pinned tags stay options.
- A tool row is used only when its archive is `boink-VERSION-TARGET.tar.gz`; the binary is installed byte for byte.
- Grammars: Roc in holes and scripts is `source.roc.boink`, with embedded languages for Roc and CSS.

## Before 0.0.2 (unreleased)

- The boink language server (`boink lsp`) for `.boink` files: diagnostics, completion, hover, go to definition; settings `boink.roc.path`, `boink.lsp.debounceMs`, `boink.lsp.checkTimeoutMs`, `boink.trace.server`.
- A managed boink binary: `boink.path`, else a checked download from the Boink GitHub releases (`boink.version`, `boink.download.enabled`, `boink.releaseRepo`) with a daily update check, else `boink` on `PATH`.
- Commands: Restart Language Server, Check for boink Updates, Show Output, Show boink Binary Info; a status bar item.
- Outline, breadcrumbs and Go to Symbol for scripts, snippets and blocks; folding of elements, scripts, styles, comments and blocks.
- Syntax highlighting.
