//! Zed extension for boink `.boink` templates (docs/TEMPLATES_DESIGN.md 12.2).
//!
//! The language server is `boink lsp`, found on PATH. Zed's own `lsp.boink.binary`
//! setting, when it has a `path`, replaces this command entirely, arguments
//! included: it then needs `"arguments": ["lsp"]`. `lsp.boink.initialization_options`
//! reach the server as they are: `roc` (the roc of the save check), `boink`,
//! `debounceMs`, `checkTimeoutMs`.

use zed::settings::LspSettings;
use zed_extension_api::{self as zed, LanguageServerId, Result};

const BOINK_BINARY: &str = "boink";

struct BoinkExtension;

impl zed::Extension for BoinkExtension {
    fn new() -> Self {
        BoinkExtension
    }

    fn language_server_command(&mut self, id: &LanguageServerId, worktree: &zed::Worktree) -> Result<zed::Command> {
        if id.as_ref() != "boink" {
            return Err(format!("unknown language server {id}"));
        }
        let path = worktree.which(BOINK_BINARY).ok_or_else(|| {
            format!(
                "{BOINK_BINARY} not found. Build it (in roc-shpadoinkle: zig build boink, then zig-out/bin/boink), \
                 put it on PATH, or set lsp.boink.binary in Zed settings, its path and \"arguments\": [\"lsp\"]."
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

zed::register_extension!(BoinkExtension);
