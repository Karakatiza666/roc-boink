#!/bin/bash
# No usable GPU (GP1; platforms/blitz/host/src/gpu.rs): an app whose window cannot be drawn ends
# with status 1 and one line that says what is missing and how to check it, never with a panic
# or a blank window. later.roc in real windows on this display (X11 or Wayland): with no Vulkan driver, with one
# that goes away between two windows, with a WGPU_ADAPTER_NAME that names none, and with a
# Vulkan layer (fail_layer.c) that makes one call of the driver fail, for the first window and
# for a later one, and the swapchain of a resize (GR1); the first window opens at the size of
# its `attr_of("size")` (WS1).
#
#   tests/blitz/gpu/run.sh LATER_BIN FAIL_LAYER_SO
#
# Exit 0 pass, 1 fail, 77 skip (no display, or no lavapipe for the cases that need a driver).
set -u
bin=${1:?usage: run.sh LATER_BIN FAIL_LAYER_SO} so=${2:?usage: run.sh LATER_BIN FAIL_LAYER_SO}
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || { echo "[gpu] skip: no DISPLAY or WAYLAND_DISPLAY"; exit 77; }
lvp=/usr/share/vulkan/icd.d/lvp_icd.json
[ -f $lvp ] || { echo "[gpu] skip: no lavapipe ($lvp)"; exit 77; }
tmp=${TMPDIR:?run.sh needs TMPDIR (scripts/blitz.sh sets it)}/blitz-gpu
mkdir -p "$tmp/layers"
ulimit -c 0
# An explicit layer, on only where a case names it (VK_INSTANCE_LAYERS).
printf '{ "file_format_version": "1.2.0", "layer": { "name": "VK_LAYER_BOINK_fail", "type": "GLOBAL", "library_path": "%s", "api_version": "1.3.0", "implementation_version": "1", "description": "fails one call", "functions": { "vkNegotiateLoaderLayerInterfaceVersion": "vkNegotiateLoaderLayerInterfaceVersion" } } }\n' "$so" > "$tmp/layers/fail.json"

bad=0
fail() { echo "[gpu] FAIL $name: $1"; sed 's/^/[gpu]   /' "$tmp/log"; bad=1; }
drivers() { echo "VK_DRIVER_FILES=$1" "VK_ICD_FILENAMES=$1"; }
layer=("VK_LAYER_PATH=$tmp/layers" VK_INSTANCE_LAYERS=VK_LAYER_BOINK_fail)

# runs NAME [VAR=VALUE...] -- [ARG...]: the app opens its windows and ends with status 0.
# ends NAME WINDOWS LINE REASON [VAR=VALUE...] -- [ARG...]: it ends with status 1, after WINDOWS
# windows opened; the line is LINE, exactly, and then a reason that matches REASON (grep -E),
# and it is the only such line. Nothing panics, and the model is freed.
run() {
	local env=()
	while [ "$1" != -- ]; do env+=("$1"); shift; done
	shift
	code=0
	env "${env[@]}" timeout 30 "$bin" "$@" --boink-exit-after 2500 > "$tmp/log" 2>&1 || code=$?
}
runs() {
	name=$1
	shift
	run "$@"
	[ $code -eq 0 ] && grep -qF 'for 2 windows' "$tmp/log" && ! grep -q 'usable GPU' "$tmp/log" || { fail "exit $code, expected 0 and two windows"; return; }
	echo "[gpu] ok $name: two windows"
}
checked() { # WINDOWS LINE REASON
	local lines opened n
	lines=$(grep 'usable GPU' "$tmp/log")
	n=$(grep -c 'usable GPU' "$tmp/log")
	opened=$(grep -c '^\[host\] window [0-9]*: opened ' "$tmp/log")
	[ $code -eq 1 ] || { fail "exit $code, expected 1"; return; }
	[ "$n" -eq 1 ] || { fail "$n lines, expected one"; return; }
	case $lines in "$2"*) ;; *) fail "expected the line $2"; return ;; esac
	echo "${lines#"$2"}" | grep -qE "^$3\$" || { fail "expected a reason like $3"; return; }
	[ "$opened" -eq "$1" ] || { fail "$opened windows opened, expected $1"; return; }
	! grep -qE 'panicked|Aborted|FATAL|live Roc|tasks left' "$tmp/log" || { fail "not a clean end"; return; }
	echo "[gpu] ok $name: $lines"
}
ends() {
	name=$1
	local windows=$2 line=$3 reason=$4
	shift 4
	run "$@"
	checked "$windows" "$line" "$reason"
}
line() { echo "[host] no usable GPU: $1 for window $2. A window needs a Vulkan driver; check with \`vulkaninfo --summary\` (docs/RECIPES.md, \"No usable GPU\"): "; }

# The controls: lavapipe, alone and through the layer that fails nothing.
runs "control" $(drivers $lvp) -- both
runs "control with the layer" $(drivers $lvp) "${layer[@]}" -- both
# WS1: the first window's `size` is an `attr_of`, written after the clone that opens the
# window: it opens at that size (300x200), not at the default 800x600.
name="dynamic size at open"
grep -qF '[host] window 0: opened "First" ' "$tmp/log" && grep -F '[host] window 0: opened "First" ' "$tmp/log" | grep -qF '(logical 300x200)' || fail "window 0 did not open at the size of its attr_of (logical 300x200)"
[ $bad -ne 0 ] || echo "[gpu] ok $name: window 0 opened at 300x200"

# The first window. No Vulkan driver: wgpu's GL has no surface to present to; with no GL either
# (or not allowed to use it), no surface can be made.
ends "no driver" 0 "$(line 'no GPU adapter' 0)" 'No suitable graphics adapter found; .*' VK_DRIVER_FILES= VK_ICD_FILENAMES= --
ends "no driver, two windows at the start" 0 "$(line 'no GPU adapter' 0)" 'No suitable graphics adapter found; .*' VK_DRIVER_FILES= VK_ICD_FILENAMES= -- both
ends "no driver, a second window in the first turn" 0 "$(line 'no GPU adapter' 0)" 'No suitable graphics adapter found; .*' VK_DRIVER_FILES= VK_ICD_FILENAMES= -- soon
ends "no driver, the app exits" 0 "$(line 'no GPU adapter' 0)" 'No suitable graphics adapter found; .*' VK_DRIVER_FILES= VK_ICD_FILENAMES= -- soon quits
ends "no driver and no GL" 0 "$(line 'no surface' 0)" '.+' WGPU_BACKEND=vulkan VK_DRIVER_FILES= VK_ICD_FILENAMES= --
ends "no adapter of that name" 0 "$(line 'no GPU adapter' 0)" 'WGPU_ADAPTER_NAME=nothing names no adapter that can present to the surface' $(drivers $lvp) WGPU_ADAPTER_NAME=nothing --
ends "no adapter that can present" 0 "$(line 'no GPU adapter' 0)" 'No suitable graphics adapter found; .*' $(drivers $lvp) "${layer[@]}" FAIL=present --
ends "no device" 0 "$(line 'no GPU device' 0)" '.+' $(drivers $lvp) "${layer[@]}" FAIL=device --
ends "no swapchain" 0 "$(line 'no configured surface' 0)" 'Validation Error Caused by: .+' $(drivers $lvp) "${layer[@]}" FAIL=swapchain --

# A later window: the first one has drawn, the second opens 1 s later.
ends "no adapter that can present, later" 1 "$(line 'no GPU adapter' 1)" 'No suitable graphics adapter found; .*' $(drivers $lvp) "${layer[@]}" FAIL=present:1 --
ends "no adapter that can present, later, the app exits" 1 "$(line 'no GPU adapter' 1)" 'No suitable graphics adapter found; .*' $(drivers $lvp) "${layer[@]}" FAIL=present:1 -- quits
ends "no swapchain, later" 1 "$(line 'no configured surface' 1)" 'Validation Error Caused by: .+' $(drivers $lvp) "${layer[@]}" FAIL=swapchain:1 --
# A resize whose swapchain fails (GR1): the first window grows 1 s after the start (on Wayland
# the window's first configure already makes its swapchain again, WL1).
ends "no swapchain at a resize" 1 "$(line 'no configured surface' 0)" 'Validation Error Caused by: .+' $(drivers $lvp) "${layer[@]}" FAIL=resize -- grows
# (with a device of its own, BOINK_SHARED_GPU=0)
ends "no device, later" 1 "$(line 'no GPU device' 1)" '.+' $(drivers $lvp) BOINK_SHARED_GPU=0 "${layer[@]}" FAIL=device:1 --
# The driver goes away after the first window opened.
goes() { # NAME LINE REASON [VAR=VALUE...]
	name=$1
	local line=$2 reason=$3
	shift 3
	cp $lvp "$tmp/lvp.json"
	: > "$tmp/log"
	env "$@" BOINK_SHARED_GPU=0 $(drivers "$tmp/lvp.json") timeout 30 "$bin" --boink-exit-after 2500 2>&1 |
		while IFS= read -r l; do
			echo "$l" >> "$tmp/log"
			case $l in *"window 0: opened"*) rm -f "$tmp/lvp.json" ;; esac
		done
	code=${PIPESTATUS[0]}
	checked 1 "$line" "$reason"
}
goes "no driver, later" "$(line 'no GPU adapter' 1)" 'No suitable graphics adapter found; .*'
goes "no driver and no GL, later" "$(line 'no surface' 1)" '.+' WGPU_BACKEND=vulkan
exit $bad
