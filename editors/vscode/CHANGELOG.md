# Changelog

## 0.1.0

- The boink language server (`boink lsp`) for `.boink` files: diagnostics, completion, hover, go to definition; settings `boink.roc.path`, `boink.lsp.debounceMs`, `boink.lsp.checkTimeoutMs`, `boink.trace.server`.
- A managed boink binary: `boink.path`, else a checked download from the Boink GitHub releases (`boink.version`, `boink.download.enabled`, `boink.releaseRepo`) with a daily update check, else `boink` on `PATH`.
- Commands: Restart Language Server, Check for boink Updates, Show Output, Show boink Binary Info; a status bar item.
- Outline, breadcrumbs and Go to Symbol for scripts, snippets and blocks; folding of elements, scripts, styles, comments and blocks.
- Syntax highlighting.
