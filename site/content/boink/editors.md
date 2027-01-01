---
description: "Set up VS Code, Zed or another editor for .boink files with the Boink language server."
---
<script lang="roc" component>
import PlatformLink
</script>

`boink lsp` is the language server for `.boink` files. Each Boink release ships an extension for VS Code, and the Zed extension is in the repository. Any other editor with LSP support can start the server itself.

## What you get

- Boink errors as you type, at their location in the file.
- Roc errors when you save, at the lines of the `.boink` file.
- Completion of fields, names, blocks and components.
- Hover information: the type of a name, and on an event handler, what it reads and writes.
- Go to definition of a component, a snippet, a model field or a script function.

Errors that only the Roc compiler finds, such as a type mismatch in `{...}`, appear on save, not as you type. The server does not format code.

## VS Code

Download `boink-vscode-0.0.10.vsix` from the [releases](https://github.com/Karakatiza666/roc-boink/releases), then install it:

```sh
code --install-extension boink-vscode-0.0.10.vsix
```

The extension adds syntax highlighting, folding and an outline, and starts the server. It looks for `boink` in this order:

1. The executable that the setting `boink.path` names.
2. The boink of its own release, which it downloads once and verifies.
3. `boink` on your `PATH`.

| Setting | Use |
|---|---|
| `boink.path` | Your own boink, such as one that you built |
| `boink.version` | Another release: a tag, or `"latest"` |
| `boink.roc.path` | The `roc` that checks on save, when it is not on your `PATH` |

## Zed

The Zed extension is in the `editors/zed` directory of the repository. It is a development extension: run `zed: install dev extension` and choose that directory.

Zed builds the grammar from the repository and commit that `editors/zed/extension.toml` names. To try your own grammar changes, set `repository` there to a `file://` URL of your checkout, and `rev` to your commit id.

The Zed extension looks for `boink` in this order:

1. The executable that the Zed setting `lsp.boink.binary` names.
2. `boink` on your `PATH`.
3. The boink of its own release, which it downloads once.

## Other editors

Start this command as the language server for `.boink` files. It speaks the Language Server Protocol over standard input and output:

```sh
boink lsp
```

For syntax highlighting, the repository has a tree-sitter grammar in `editors/tree-sitter-boink`.

> [!NOTE]
> The check on save runs `roc`. Use the Roc version that your boink was built with, as in <PlatformLink page="getting-started#install" text="Getting started" />.
