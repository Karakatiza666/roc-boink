//! Zed extension for boink `.boink` templates (docs/TEMPLATES_DESIGN.md 12.2).
//!
//! The language server is `boink lsp`. The boink it runs, in this order:
//! 1. Zed's own `lsp.boink.binary` setting, when it has a `path`: it replaces this command
//!    entirely, arguments included, so it needs `"arguments": ["lsp"]`.
//! 2. `boink` on PATH.
//! 3. The boink of the extension's own version (the Boink release it ships with, the crate
//!    version): the archive `boink-VERSION-TARGET.tar.gz` of the GitHub release VERSION of
//!    Karakatiza666/roc-boink, downloaded once into `boink-VERSION-TARGET/` of the extension's
//!    work directory and reused from there. TARGET is x86_64-linux, aarch64-linux,
//!    x86_64-windows or aarch64-macos; on another machine, set `lsp.boink.binary` or put boink
//!    on PATH.
//!
//! `lsp.boink.initialization_options` reach the server as they are: `roc` (the roc of the save
//! check), `boink`, `debounceMs`, `checkTimeoutMs`.

use std::fs;

use zed::settings::LspSettings;
use zed_extension_api::{self as zed, LanguageServerId, Result};

const BOINK_BINARY: &str = "boink";
const RELEASE_REPO: &str = "Karakatiza666/roc-boink";
/// The Boink release this extension belongs to (Cargo.toml's version, the same as extension.toml's).
const VERSION: &str = env!("CARGO_PKG_VERSION");

struct BoinkExtension {
    cached: Option<String>,
}

/// The release target of this machine, or an error that says what to do instead.
fn target() -> Result<(&'static str, &'static str)> {
    let (os, arch) = zed::current_platform();
    let t = match (os, arch) {
        (zed::Os::Linux, zed::Architecture::X8664) => "x86_64-linux",
        (zed::Os::Linux, zed::Architecture::Aarch64) => "aarch64-linux",
        (zed::Os::Windows, zed::Architecture::X8664) => "x86_64-windows",
        (zed::Os::Mac, zed::Architecture::Aarch64) => "aarch64-macos",
        _ => {
            return Err(format!(
                "Boink {VERSION} has no boink for this machine ({os:?}, {arch:?}); the releases have x86_64-linux, \
                 aarch64-linux, x86_64-windows and aarch64-macos. Build boink (zig build boink), put it on PATH, \
                 or set lsp.boink.binary in Zed settings, its path and \"arguments\": [\"lsp\"]."
            ))
        }
    };
    let exe = if matches!(os, zed::Os::Windows) { "boink.exe" } else { "boink" };
    Ok((t, exe))
}

impl BoinkExtension {
    /// The managed boink of VERSION: downloaded once, then reused.
    fn managed(&mut self, id: &LanguageServerId) -> Result<String> {
        if let Some(p) = &self.cached {
            if fs::metadata(p).is_ok_and(|m| m.is_file()) {
                return Ok(p.clone());
            }
        }
        let (t, exe) = target()?;
        let dir = format!("boink-{VERSION}-{t}");
        let bin = format!("{dir}/bin/{exe}");
        if !fs::metadata(&bin).is_ok_and(|m| m.is_file()) {
            zed::set_language_server_installation_status(id, &zed::LanguageServerInstallationStatus::CheckingForUpdate);
            let release = zed::github_release_by_tag_name(RELEASE_REPO, VERSION)
                .map_err(|e| format!("the release {VERSION} of {RELEASE_REPO}: {e}"))?;
            let name = format!("boink-{VERSION}-{t}.tar.gz");
            let asset = release
                .assets
                .iter()
                .find(|a| a.name == name)
                .ok_or_else(|| format!("the release {VERSION} of {RELEASE_REPO} has no {name}"))?;
            zed::set_language_server_installation_status(id, &zed::LanguageServerInstallationStatus::Downloading);
            fs::remove_dir_all(&dir).ok();
            zed::download_file(&asset.download_url, &dir, zed::DownloadedFileType::GzipTar)
                .map_err(|e| format!("downloading {name}: {e}"))?;
            zed::make_file_executable(&bin)?;
            // Other versions' downloads are removed.
            if let Ok(entries) = fs::read_dir(".") {
                for e in entries.flatten() {
                    let n = e.file_name().to_string_lossy().into_owned();
                    if n.starts_with("boink-") && n != dir {
                        fs::remove_dir_all(e.path()).ok();
                    }
                }
            }
            zed::set_language_server_installation_status(id, &zed::LanguageServerInstallationStatus::None);
        }
        self.cached = Some(bin.clone());
        Ok(bin)
    }
}

impl zed::Extension for BoinkExtension {
    fn new() -> Self {
        BoinkExtension { cached: None }
    }

    fn language_server_command(&mut self, id: &LanguageServerId, worktree: &zed::Worktree) -> Result<zed::Command> {
        if id.as_ref() != "boink" {
            return Err(format!("unknown language server {id}"));
        }
        let command = match worktree.which(BOINK_BINARY) {
            Some(path) => path,
            None => self.managed(id)?,
        };
        Ok(zed::Command { command, args: vec!["lsp".into()], env: worktree.shell_env() })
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
