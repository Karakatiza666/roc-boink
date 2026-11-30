# Joy

Parts of this repository are copied or adapted from [Joy](https://github.com/niclas-ahden/joy), commit `48bc95e0b824364104b8731104a2c326da7c414e` (after 0.34.0), Copyright 2024 Niclas Åhdén, Apache License 2.0 ([LICENSE](LICENSE), the upstream file). Joy has no NOTICE file. Every file below but `style.css` was changed here.

| File | From Joy |
|---|---|
| `hostlib/mem.zig`, `roc.zig`, `intern.zig`, `wordbuf.zig`, `canary.zig`, `engine/lis.zig` | `host/host.rs`, ported to Zig |
| `hostlib/engine/keyed.zig` | The keyed diff of `host/host.rs`, adapted |
| `hostlib/alloc.zig` | The exported functions and the 16-byte block header of `host/host.rs`. The allocator itself is not Joy's |
| `platforms/web/host/host.zig` | The entry points, event and reply plumbing of `host/host.rs`, ported to Zig |
| `platforms/web/www/runtime.js` | Parts of `www/runtime.js` (the command loop, interned names, effects) |
| `platforms/web/www/serve.mjs`, `dev.mjs` | `www/serve.mjs` (the route table, the headers, the test answers; `dev.mjs` took the shape of the server from `serve.mjs`) |
| `platforms/web/www/index.html`, and the pages of examples that started as it (`examples/hydrate/www/`, `examples/svg/www/`, `examples/shared/www/`, `examples/spa/www/`) | `www/index.html`: the page, the `mount` script and, but in `shared`, the style line |
| `examples/debounce.roc`, `fetch.roc`, `keyboard.roc`, `modal.roc`, `navigation.roc`, `ports.roc`, `time.roc`, `upload.roc` and their specs | The example or test app of the same name, and its browser test |
| `examples/jsbench.roc`, `examples/jsbench_tpl/`, `tests/e2e/jsbench_test.roc` | `tests/apps/jsbench_keyed.roc`, `tests/check_jsbench.mjs` |
| `examples/todomvc/`, `examples/todomvc_tpl/` | `examples/todomvc/`: what the app does and its DOM, its tests (now specs) and their helpers, `www/index.html`, and `www/style.css` unchanged |
| `tests/e2e/Browser.roc`, `run.roc`, `counter_test.roc` | `tests/e2e/` |
| `packages/core/Ctx.roc` | `platform/Http.roc` and `platform/WebCrypto.roc`: `http_try`, the shapes of `Header` and `Algorithm`, `to_hex`, `algorithm_name` |
| `packages/core/Io.roc` (about lines 516 to 522), `packages/core/Await.roc` (about lines 72, 104 to 110) | `platform/` |
| `packages/html/Html.roc` | The key names and bits of `platform/Keyboard.roc` |
| `platforms/web/main.roc` | `drop_*_for_host` of `platform/main.roc` |
| `examples/tasks/specs/tasks.scm` | The text of the uploaded file, from the upload test |
| `scripts/bench.mjs` | The operations, from the jsbench benchmark scripts |

Third parties behind some of these: many declarations of `examples/todomvc/www/style.css` also match [tastejs/todomvc-app-css](https://github.com/tastejs/todomvc-app-css) (CC-BY-4.0, Sindre Sorhus); the words and ids of the jsbench apps come from [js-framework-benchmark](https://github.com/krausest/js-framework-benchmark) (Apache-2.0).
