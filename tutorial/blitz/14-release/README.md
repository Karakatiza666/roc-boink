# 14. A release build

A release is one executable file that you can give to another person. `boink dev` is for development, so build the file with `boink build`:

```sh
cd tutorial/blitz/14-release
boink build --opt=size --output=hello app.roc
./hello
```

The file `hello` contains your code, the page and the Blitz renderer. Copy it to another computer of the same kind and run it there. There is nothing to install.

The page is the counter from [lesson 1](../01-first-window) without the title. Your code is the same in development and in the release:

```html
<main>
	<h1>Hello, desktop</h1>
	<p>You clicked {count} times.</p>
	<button onclick={|_| count = count + 1}>Click me</button>
</main>
```

`--opt=size` makes a small program, `--opt=speed` (the default) makes a fast one, and `--opt=dev` builds quickly while you work.

The computer that runs the file needs a graphics driver: Vulkan on Linux, Direct3D 12 or Vulkan on Windows. Without one, the app stops and writes one line to standard error that says what is missing.

boink builds the file for the system that you build on. A project made by `boink new` uses the released platform and can build for another system. Add `--target=x64mingw` for Windows or `--target=arm64glibc` for Linux on ARM.

The released platform has no macOS target, so a project made by `boink new` does not build for macOS, also on a Mac. On a Mac, build your app in a checkout of this repository, as this lesson does: `app.roc` names the platform by a path (`pf: platform "../../../platforms/blitz/main.roc"`). This needs Rust and Apple's command line tools (`xcode-select --install`). Run `scripts/blitz.sh host` one time (the first `boink dev` also does this), then `boink build`.

[Release bundle](../../../site/content/blitz/release.md) lists what the computer of the user needs.

## Try it

- Build with `--opt=speed` and with `--opt=size` and compare the sizes with `ls -l`. The renderer is most of the file, so the two differ little.
- Run `./hello`, click, close it and run it again. The count starts from `init!` each time.

Next: [DVUI, 1. Your first window](../../dvui/01-first-window)
