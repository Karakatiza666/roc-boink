# 6. A release build

`boink dev` is for working. To hand your app to someone, build it once:

```sh
cd tutorial/desktop/06-release
boink build --opt=size --output=hello app.roc
```

The result is one executable file, `hello`. It has the page, the Blitz renderer and your code in it. Copy it anywhere on the same kind of machine and run it with `./hello`.

The page is the counter from lesson 1: nothing in your code changes between development and release. The difference is the build: `--opt=size` makes the smallest program, `--opt=speed` (the default) the fastest, and `--opt=dev` builds quickly while you work.

The machine that runs the file needs a graphics driver: Vulkan on Linux, Metal on macOS, Direct3D 12 or Vulkan on Windows. With none, the app stops and says so in one line on standard error, with the command that tells you what is missing.

The file is made for the system you build on. A project made by `boink new`, which uses the released platform, can also make one for another: add `--target=x64mingw` for Windows or `--target=arm64glibc` for Linux on ARM. For macOS, build on a Mac.

## Try it

- Build once with `--opt=speed` and once with `--opt=size`, and compare the file sizes with `ls -l`.
- Run `./hello` twice. Is the count the same? (It starts from `init!` each time.)

Next: [Phone, 1. First app](../../phone/01-first-app)
