---
description: "Learn what a Blitz app does on a computer with no usable GPU, what a window needs on each system and how to check it."
---

A Blitz window is drawn on the GPU. When it cannot be drawn, the app ends with exit status 1 and one line on standard error:

```sh
[host] no usable GPU: no GPU adapter for window 0. A window needs a Vulkan driver; check with `vulkaninfo --summary` ...
```

The line states what could not be created, for which window (0 is the main one), what a window needs, how to check it, and the reason that the graphics library gave.

## What a window needs

| System | Needs | Check with | When it is missing |
|---|---|---|---|
| Linux | A Vulkan driver. OpenGL alone is not enough | `vulkaninfo --summary` (package `vulkan-tools`): it lists at least one device | Install the Vulkan driver of the GPU: `mesa-vulkan-drivers` for Intel and AMD on Debian, Ubuntu and Fedora, NVIDIA's own driver for NVIDIA |
| Windows | A driver with Direct3D 12 or Vulkan | `dxdiag`, tab Display: "Feature Levels" has 11_0 or higher | Install the driver of the GPU maker |
| macOS | A GPU with Metal | `system_profiler SPDisplaysDataType`: a line `Metal Support` | A virtual machine may have none |

## Virtual machines and servers

A Linux computer with no GPU, such as many virtual machines, can use Mesa's software driver, lavapipe. It is in the same package and draws on the CPU.

## A driver that is there but not found

These environment variables can hide a working driver. Unset them and start the app again.

| Variable | What it chooses |
|---|---|
| `VK_DRIVER_FILES`, `VK_ICD_FILENAMES` | The drivers that Vulkan may load (Linux) |
| `WGPU_BACKEND` | The graphics API |
| `WGPU_ADAPTER_NAME` | The GPU |

## Tests need no window

`boink test` and headless runs of an app need no GPU. An app that computes on the GPU in a headless run still needs an adapter. See [GPU compute](/docs/boink/gpu).
