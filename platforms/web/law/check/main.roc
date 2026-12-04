## The render law check, on (docs/BOINK_SIGNALS.md, 8.4). The
## platform depends on this package. A release build replaces it with
## ../release/main.roc (`roc build --replace-dep`), so the app has no static render.
package [Law] { core: "../../../../packages/core/main.roc", roc: "nightly-2026-11-30-67e986d" }
