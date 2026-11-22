//! Zed extension for shpc `.shp` templates (docs/SHPC_DESIGN.md 12.2).
//!
//! The language server is `shpc lsp`, found on PATH. Zed's own `lsp.shpc.binary`
//! setting, when it has a `path`, replaces this command entirely, arguments
//! included: it then needs `"arguments": ["lsp"]`. `lsp.shpc.initialization_options`
//! reach the server as they are: `roc` (the roc of the save check), `shpc`,
//! `debounceMs`, `checkTimeoutMs`.

use zed::settings::LspSettings;
use zed_extension_api::{self as zed, LanguageServerId, Result};

const SHPC_BINARY: &str = "shpc";

struct ShpExtension;

impl zed::Extension for ShpExtension {
    fn new() -> Self {
        ShpExtension
    }

    fn language_server_command(&mut self, id: &LanguageServerId, worktree: &zed::Worktree) -> Result<zed::Command> {
        if id.as_ref() != "shpc" {
            return Err(format!("unknown language server {id}"));
        }
        let path = worktree.which(SHPC_BINARY).ok_or_else(|| {
            format!(
                "{SHPC_BINARY} not found. Build it (in roc-shpadoinkle: zig build shpc, then zig-out/bin/shpc), \
                 put it on PATH, or set lsp.shpc.binary in Zed settings, its path and \"arguments\": [\"lsp\"]."
            )
        })?;
        Ok(zed::Command { command: path, args: vec!["lsp".into()], env: worktree.shell_env() })
    }

    fn language_server_initialization_options(
        &mut self,
        id: &LanguageServerId,
        worktree: &zed::Worktree,
    ) -> Result<Option<zed::serde_json::Value>> {
        LspSettings::for_worktree(id.as_ref(), worktree).map(|s| s.initialization_options)
    }

    fn language_server_workspace_configuration(
        &mut self,
        id: &LanguageServerId,
        worktree: &zed::Worktree,
    ) -> Result<Option<zed::serde_json::Value>> {
        LspSettings::for_worktree(id.as_ref(), worktree).map(|s| s.settings)
    }
}

zed::register_extension!(ShpExtension);
