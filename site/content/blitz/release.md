---
description: "Build a Blitz desktop app into one executable, choose the optimization, build for another system and know what the user's computer needs."
---

`boink build` makes one executable. It holds your code, the renderer and the assets that you compiled in.

```sh
boink build --opt=size --output=hello app.roc
./hello
```

Copy the file to a machine of the same kind and run it. There is no installer and no runtime to install.

## Choose the build

| Option | Result |
|---|---|
| `--opt=speed` (the default) | The fastest program |
| `--opt=size` | The smallest program |
| `--opt=dev` | A quick build, for work |

## Other systems

The released platform builds for these targets:

| `--target` | For |
|---|---|
| `x64glibc` | Linux on x86_64 |
| `arm64glibc` | Linux on AArch64 |
| `x64mingw` | Windows on x86_64 |

With no `--target` you get the system that you build on. With `--target` you can build for another one, for example a Windows program on Linux:

```sh
boink build --opt=size --target=x64mingw --output=hello.exe app.roc
```

The released platform has no macOS target.

## What the user's computer needs

| System | Needs |
|---|---|
| Linux | glibc 2.31 or newer, a desktop session and a Vulkan driver |
| Windows | A driver with Direct3D 12 or Vulkan |

Without a usable driver the app ends and says so. See [No usable GPU](/docs/blitz/no-gpu).

`Desktop.open!` and `Desktop.notify!` call `xdg-open` and `notify-send`, so a Linux machine needs them for these features.

## Data of the app

The model starts from `init!` at each start. Keep what must last with [storage](/docs/boink/storage) or in files. On a Blitz app, `Stored.local` is the file `boink-storage.json` in the app's data directory, whose name is that of the executable or `BOINK_APP_NAME`.

> [!NOTE]
> If you rename the executable, the app looks for its data in another directory.
