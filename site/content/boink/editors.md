---
description: "Set up VS Code, Zed or another editor for .boink files with the Boink language server."
---
<script lang="roc" component>
import PlatformLink
</script>

`boink lsp` is the language server of `.boink` files. Each release of Boink has an extension for VS Code. The extension for Zed is in the repository. Another editor can start the server itself.

## What you get

- Errors of boink as you type, at their place in the file.
- Errors of Roc when you save, at the lines of the `.boink` file.
- Completion of fields, names, blocks and components.
- Hover, which shows the type of a name, and on a handler what it reads and writes.
- Go to definition of a component, a snippet, a field of the model or a function of the script.

Errors that only Roc finds, such as a wrong type in `{...}`, appear on save and not while you type. The server does not format code.

## VS Code

Download `boink-vscode-0.0.9.vsix` from the [releases](https://github.com/Karakatiza666/roc-boink/releases), then install it:

```sh
code --install-extension boink-vscode-0.0.9.vsix
```

The extension adds highlighting, folding and an outline, and starts the server. It chooses a `boink` in this order:

1. The program that the setting `boink.path` names.
2. The boink of its own release, which it downloads once and checks.
3. `boink` on your `PATH`.

| Setting | Use |
|---|---|
| `boink.path` | A boink of your own, such as one that you built |
| `boink.version` | Another release: a tag, or `"latest"` |
| `boink.roc.path` | The `roc` that checks on save, when it is not on your `PATH` |

## Zed

The Zed extension is in the directory `editors/zed` of the repository. It is a development extension: run `zed: install dev extension` and choose that folder.

Zed builds the grammar from the repository and commit that `editors/zed/extension.toml` names. To use a grammar change of your own, set `repository` there to a `file://` URL of your checkout, and `rev` to the id of your commit.

The Zed extension chooses a `boink` in this order:

1. The program that the Zed setting `lsp.boink.binary` names.
2. `boink` on your `PATH`.
3. The boink of its own release, which it downloads once.

## Other editors

Start this command as a language server for files that end in `.boink`. It speaks the Language Server Protocol on standard input and output:

```sh
boink lsp
```

For highlighting, the repository has a tree-sitter grammar in `editors/tree-sitter-boink`.

> [!NOTE]
> The check on save runs `roc`. Use the version of Roc that your boink was built with, as in <PlatformLink page="getting-started#install" text="Getting started" />.
