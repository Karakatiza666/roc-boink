# Joy

Parts of this repository are copied or adapted from [Joy](https://github.com/niclas-ahden/joy), commit `48bc95e0b824364104b8731104a2c326da7c414e` (after 0.34.0), Copyright 2024 Niclas Åhdén, Apache License 2.0 ([LICENSE](LICENSE), the upstream file). Joy has no NOTICE file. Every file below but `style.css` was changed here. This table is the one list of these files (scripts/licenses-check.py checks it): one line per file or directory, by its path in the Boink repository. A rewrite removes its line.

| File | From Joy |
|---|---|
| `hostlib/mem.zig` | `host/host.rs`, ported to Zig |
| `hostlib/roc.zig` | `host/host.rs`, ported to Zig |
| `hostlib/intern.zig` | `host/host.rs`, ported to Zig |
| `hostlib/wordbuf.zig` | `host/host.rs`, ported to Zig |
| `hostlib/canary.zig` | `host/host.rs`, ported to Zig |
| `hostlib/alloc.zig` | The exported functions and the 16-byte block header of `host/host.rs`. The allocator itself is not Joy's |
| `platforms/web/host/host.zig` | The entry points, event and reply plumbing of `host/host.rs`, ported to Zig |
| `platforms/web/www/runtime.js` | Parts of `www/runtime.js` (the command loop, interned names, effects; the shape of the refusal of `javascript:` URLs and of event handler attributes (`on` and a letter), `refuses`); the rules, not the code, of the form fields' write-back: only a field with a hole is shown again, and a radio's group with it; the caret after a transformed edit; the end of a composition, and Firefox's `input` after `compositionend`; and a select's option chosen again when its options change (`restoreControl`, `pinChecked`, `writeValue`, `compositionend`, `pinOptions`) |
| `hostlib/urls.zig` | The shape of the `javascript:` refusal (`refuses`) |
| `platforms/web/www/serve.mjs` | `www/serve.mjs` (the route table, the headers, the test answers) |
| `platforms/web/www/dev.mjs` | The shape of the server, from `www/serve.mjs` through our `serve.mjs` |
| `platforms/web/www/index.html` | `www/index.html`: the page, the `mount` script and the style line |
| `examples/hydrate_l3/www/test-page.html` | `www/index.html`: the page, the `mount` script and the style line |
| `examples/svg_l3/www/test-page.html` | `www/index.html`: the page, the `mount` script and the style line |
| `examples/shared_l3/www/test-page.html` | `www/index.html`: the page and the `mount` script |
| `examples/spa_l3/www/index.html` | `www/index.html`: the page (the shell that `boink build` adds its boot to) |
| `examples/debounce_l3/app.roc` | The example or test app of the same name |
| `examples/debounce_l3/specs/` | Its browser test, now specs |
| `examples/fetch_l3/app.roc` | The example or test app of the same name |
| `examples/fetch_l3/specs/` | Its browser test, now specs |
| `examples/keyboard_l3/app.roc` | The example or test app of the same name |
| `examples/keyboard_l3/specs/` | Its browser test, now specs |
| `examples/modal_l3/app.roc` | The example or test app of the same name |
| `examples/modal_l3/specs/` | Its browser test, now specs |
| `examples/navigation_l3/app.roc` | The example or test app of the same name |
| `examples/navigation_l3/specs/` | Its browser test, now specs |
| `examples/ports_l3/app.roc` | The example or test app of the same name |
| `examples/ports_l3/specs/` | Its browser test, now specs |
| `examples/time_l3/app.roc` | The example or test app of the same name |
| `examples/time_l3/specs/` | Its browser test, now specs |
| `examples/upload_l3/app.roc` | The example or test app of the same name |
| `examples/upload_l3/specs/` | Its browser test, now specs |
| `examples/jsbench_l3/app.roc` | `tests/apps/jsbench_keyed.roc`, `tests/check_jsbench.mjs` |
| `examples/jsbench/` | `tests/apps/jsbench_keyed.roc`, `tests/check_jsbench.mjs` |
| `tests/e2e/jsbench_l3_test.roc` | `tests/apps/jsbench_keyed.roc`, `tests/check_jsbench.mjs` |
| `examples/todomvc_l3/` | `examples/todomvc_l3/`: what the app does and its DOM, its tests (now specs) and their helpers, `www/test-page.html`, and `www/style.css` unchanged |
| `examples/todomvc/` | `examples/todomvc_l3/`: what the app does and its DOM, its tests (now specs) and their helpers, `www/test-page.html`, and `www/style.css` unchanged |
| `examples/blitz/todomvc/` | `examples/todomvc_l3/`: what the app does and its DOM, through `examples/todomvc/` |
| `tests/e2e/Browser.roc` | `tests/e2e/` |
| `tests/e2e/run.roc` | `tests/e2e/` |
| `tests/e2e/counter_l3_test.roc` | `tests/e2e/` |
| `packages/core/Ctx.roc` | `platform/Http.roc` and `platform/WebCrypto.roc`: `http_try`, the shapes of `Header` and `Algorithm`, `to_hex`, `algorithm_name` |
| `packages/core/View.roc` | The shape of the `javascript:` refusal (`refuses`) |
| `packages/core/Io.roc` | `platform/` (about lines 517 to 523) |
| `packages/core/Await.roc` | `platform/` (about lines 73, 105 to 111) |
| `packages/html/Html.roc` | The key names and bits of `platform/Keyboard.roc` |
| `platforms/web/main.roc` | `drop_*_for_host` of `platform/main.roc` |
| `examples/tasks_l3/specs/tasks.scm` | The text of the uploaded file, from the upload test |
| `scripts/bench.mjs` | The operations, from the jsbench benchmark scripts |

Third parties behind some of these: many declarations of `examples/todomvc_l3/www/style.css` also match [tastejs/todomvc-app-css](https://github.com/tastejs/todomvc-app-css) (CC-BY-4.0, Sindre Sorhus); the words and ids of the jsbench apps come from [js-framework-benchmark](https://github.com/krausest/js-framework-benchmark) (Apache-2.0).
