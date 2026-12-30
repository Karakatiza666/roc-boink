---
description: "Build a Blitz desktop app into one executable, choose the optimization, build for another system and know what the user's computer needs."
---

`boink build` makes one executable. It contains your code, the renderer and the assets that you compiled in.

```sh
boink build --opt=size --output=hello app.roc
./hello
```

`boink build` also puts the folder `licenses/` beside the executable. It has the licenses of the code in your program, and they ask you to give their texts to each person who gets it. Ship the folder with the executable.

Copy the executable to a computer of the same kind and run it. There is no installer and no runtime to install.

## Choose the build

| Option | Result |
|---|---|
| `--opt=speed` (the default) | The fastest program |
| `--opt=size` | The smallest program |
| `--opt=dev` | A quick build, for use during development |

## Other systems

The released platform builds for these targets:

| `--target` | For |
|---|---|
| `x64glibc` | Linux on x86_64 |
| `arm64glibc` | Linux on AArch64 |
| `x64mingw` | Windows on x86_64 |

With no `--target`, boink builds for the system that you build on. With `--target` you can build for another one, for example a Windows program on Linux:

```sh
boink build --opt=size --target=x64mingw --output=hello.exe app.roc
```

The released platform has no macOS target.

## What the user's computer needs

| System | Needs |
|---|---|
| Linux | glibc 2.31 or newer, a desktop session and a Vulkan driver |
| Windows | A driver with Direct3D 12 or Vulkan |

Without a usable driver the app ends with an error message. See [No usable GPU](/docs/blitz/no-gpu).

A Windows app opens no console window. Its standard output and standard error go where you redirect them. Without a redirect they go to the console that started the app, but cmd and PowerShell do not wait for the app, so run it as `start /wait app.exe` in cmd to get the exit code.

On Linux, `Desktop.open!` and `Desktop.notify!` call `xdg-open` and `notify-send`, so the computer needs these programs for these features. Windows has no notifications: see [Notifications](/docs/blitz/notifications).

## Data of the app

The model starts from `init!` at each start. Keep data that must last in [storage](/docs/boink/storage) or in files. In a Blitz app, `Stored.local` is the file `boink-storage.json` in the app's data directory. The name of that directory is the name of the executable or `BOINK_APP_NAME`.

> [!NOTE]
> If you rename the executable, the app looks for its data in another directory.

To practice this in a small app, do the lesson [A release build](/tutorial/blitz/release).
