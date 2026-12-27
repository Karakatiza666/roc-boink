# 14. A release build

While you work, `boink dev` runs the app. To give the app to someone, build one program file with `boink build`. The app is the counter, and nothing in its code changes:

```html
<window title="Counter" size="320 160">
	<row pad="16" gap="8" align="center">
		<button id="dec" onclick={|_| count = count - 1}>-</button>
		<label id="count">{count}</label>
		<button id="inc" onclick={|_| count = count + 1}>+</button>
	</row>
</window>
```

Put it in your project as in [lesson 1](../01-first-window), and run this command in the project:

```sh
boink build --opt=size --output=my-app app.roc
```

`my-app` is the whole app. DVUI, SDL3, your code and your assets are inside it. `--opt=size` makes a small program, `--opt=speed` (the default) makes a fast one, and `--opt=dev` builds fastest. On x86_64 Linux, the program of this lesson is about 14 MB.

A project of `boink new` can also build for another system. Add `--target` with one of these values:

| `--target=` | System | What the computer of the user needs |
|---|---|---|
| `x64glibc` | Linux x86_64 | glibc 2.31 or newer, X11 or Wayland |
| `arm64glibc` | Linux arm64 | The same. Screen readers do not work |
| `x64mingw` | Windows x64 | Nothing more. A console window opens beside the app |
| `arm64mac` | macOS, Apple silicon | macOS 15 or newer |

For example, this builds the Windows program:

```sh
boink build --opt=size --target=x64mingw --output=my-app.exe app.roc
```

With the program, ship the license files of the platform, because they cover the code of DVUI and SDL3 inside it. [Release](../../../site/content/dvui/release.md) lists them, and shows how to build a tool without a window.

## Try it

- Build with `--opt=speed` and with `--opt=size`, and compare the sizes with `ls -l`.
- Copy `my-app` to another directory and start it. It needs no other file.
- Change `count: 0` to `count: 100` and build again. Each start of the new program shows 100.

Next: [macOS, 1. Your first window](../../macos/01-first-window)
