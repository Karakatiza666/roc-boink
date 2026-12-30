---
description: "What DVUI apps cannot do, or do differently from web apps: elements, CSS, animation, GPU and the desktop."
---

The template language, the model and the handlers are the same as on the web. This page lists what differs.

## Templates

| Web | DVUI |
|---|---|
| HTML elements | [DVUI elements](/docs/dvui/templates): `window`, `row`, `column`, `button`, ... |
| `<style>` | A [stylesheet on the window](/docs/dvui/styling) |
| `style:` | Not available |
| `<a href>` | A button with [`Router.push!`](/docs/dvui/routes) |
| `\|prevent`, `\|stop` on a handler | Not available. An event goes to one widget |
| Custom elements, `<boink:head>` | Not available |
| `<boink:port>` | Compiles, but nothing sends to it |

## Animation

[`transition:`](/docs/boink/transition), [`in:` and `out:`](/docs/boink/in-out) and [`animate:flip`](/docs/boink/animate) work. The kinds are `fade`, `fly`, `slide`, `custom` and `flip`.

| Not on DVUI | Note |
|---|---|
| `scale`, `blur`, `css`, `Spring` | Use `fade`, `fly`, `slide` or `custom` |
| CSS loops | Use `play:` on the element |

A leaving item of a list stays in its place while it fades. The items after it move up when it is removed.

Reduced motion follows the system on Linux with GNOME, on Windows and on macOS. The variable `BOINK_REDUCED_MOTION` overrides it.

## Platform

| Subject | On DVUI |
|---|---|
| Files, processes, standard input | [There](/docs/dvui/system), not in a browser |
| Streaming HTTP transfers | Not available |
| `file_body`, `file_part_body` | Work with a picked file |
| [Clipboard](/docs/boink/clipboard) | `core.Clipboard` and `pf.Clipboard` |
| [Microphone, camera and sound](/docs/boink/media) | Not available: each `Media` call says `not on DVUI` |
| HTTPS with your own certificate | `BOINK_CA_FILE=cert.pem` adds it |
| Screen readers | Not on Linux arm64 |
| Desktop notifications | An error on Windows |
| `localStorage` | [Storage](/docs/boink/storage) keeps a file in the data directory of the app |

## GPU

An app that calls [`GpuDevice.open!`](/docs/boink/gpu) draws its window with the GPU. It needs Vulkan on Linux, Direct3D 12 on Windows or Metal on macOS. Without a GPU adapter the app does not open. `boink build` and `boink dev` put the wgpu-native library and its license file beside the program. A program built by plain `roc build` returns `Unsupported` for every GPU call.

## Views in Roc

You can also write a DVUI view in Roc, with the functions of `dvui.Dvui`. A few window settings exist only there, such as [`Dvui.latency`](/docs/dvui/release#frame-latency).
