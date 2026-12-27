# 6. A release build

This lesson shows how to build your app into one executable file that you can give to someone. `boink dev` is for development, so use `boink build` for this:

```sh
cd tutorial/desktop/06-release
boink build --opt=size --output=hello app.roc
```

The result is one executable file, `hello`. It contains the page, the Blitz renderer and your code. Copy it to any computer of the same kind and run it with `./hello`.

The page is the counter from lesson 1. Nothing in your code changes between development and release. The difference is the build: `--opt=size` makes the smallest program, `--opt=speed` (the default) makes the fastest one, and `--opt=dev` builds quickly while you work.

The computer that runs the file needs a graphics driver: Vulkan on Linux, Metal on macOS, Direct3D 12 or Vulkan on Windows. Without one, the app stops and writes one line to standard error. The line contains the command that tells you what is missing.

boink builds the file for the system that you build on. A project made by `boink new`, which uses the released platform, can also build a file for another system: add `--target=x64mingw` for Windows or `--target=arm64glibc` for Linux on ARM.

The released platform has no macOS target, so a project made by `boink new` does not build for macOS, also on a Mac. On a Mac, build your app in a checkout of this repository, as this lesson does: `app.roc` names the platform by a path (`pf: platform "../../../platforms/blitz/main.roc"`). This needs Rust and Apple's command line tools (`xcode-select --install`). Run `scripts/blitz.sh host` one time (the first `boink dev` also does this), then `boink build`.

## Try it

- Build once with `--opt=speed` and once with `--opt=size`, and compare the file sizes with `ls -l`.
- Run `./hello` twice. Is the count the same? (It starts from `init!` each time.)

Next: [Phone, 1. First app](../../phone/01-first-app)
