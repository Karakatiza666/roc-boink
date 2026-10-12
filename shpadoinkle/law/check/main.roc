## The render law check, on (docs/ROC_SHPADOINKLE_WITH_SIGNALS.md, 8.4). The
## platform depends on this package. A release build replaces it with
## ../release/main.roc (`roc build --replace-dep`), so the app has no static render.
package [Law] { shp: "../../../package/core.roc" }
