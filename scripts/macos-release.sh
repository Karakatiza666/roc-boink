#!/usr/bin/env bash
# Checks of the RELEASE bundles of the macOS platform, read from outside (platforms/macos/README.md,
# "Runner checks"). The release build has no test hooks, so each check reads what a user could read:
# the process's exit status, its stderr, the unified log, `defaults`, System Events (osascript),
# `screencapture`. Run on the macOS runner (job `releases`); it needs a logged-in GUI session.
# Every command writes its findings to .tmp/release/summary.md (the job summary) and returns 1 when the
# result is wrong or missing (an app that was never built is missing). The workflow decides which
# commands gate the job (smoke, stopwatch, quarantine, bundle-cli) and which only warn (shot, ats,
# sync, deeplink).
#
#   scripts/macos-release.sh prep APP     build APP, bundle it (an icon stand-in when it has none)
#   scripts/macos-release.sh smoke APP    open the bundle with BOINK_TIMING=1 (it quits after turn 1)
#   scripts/macos-release.sh shot APP     open it, capture its window, quit it
#   scripts/macos-release.sh stopwatch    UserDefaults across two launches of Stopwatch.app
#   scripts/macos-release.sh ats          App Transport Security of HttpFetch.app (a local server)
#   scripts/macos-release.sh quarantine   About.app with a quarantine flag: spctl, open
#   scripts/macos-release.sh sync         Sync.app: another process's write of UserDefaults (ST9), the flock files (ST10)
#   scripts/macos-release.sh deeplink     Nav.app with a URL scheme: a cold launch by a link and a link while it runs (RT13)
#   scripts/macos-release.sh bundle-cli   About.app made by `boink bundle` with the real sips, iconutil and codesign:
#                                         the files, the plist, the icon, the signature, a launch; then a second run.
#                                         Also VoiceMemo.app of the Build.roc of examples/macos/voice_memo: the
#                                         microphone usage text, and the entitlements with and without `sandbox`
#
# Needs: scripts/macos.sh host (the release build) and zig build boink done first; bundle-cli also zig build plugin-host.
set -u
export LC_ALL=C
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
OUT=.tmp/macos
REL=.tmp/release
SUMMARY=$ROOT/$REL/summary.md
mkdir -p "$OUT" "$REL"

note() { printf '%s\n' "$*" | tee -a "$SUMMARY"; }

# A wrong or missing result: the command goes on and returns `bad` at its end.
bad=0
wrong() { note "- **WRONG: $***"; bad=1; }
# The app's process and window, at most 10 s each.
opened() { # name what
	wait_proc "$1" 10 || { wrong "$2: no process $1 in 10 s"; return 1; }
	wait_window "$1" 10 || { wrong "$2: no window of $1 in 10 s"; return 1; }
	sleep 1
}

bundle_name() { # app: about is About
	local name=$1
	printf '%s%s' "$(printf '%s' "${name:0:1}" | tr '[:lower:]' '[:upper:]')" "${name:1}"
}

# Wait up to N seconds for a process named NAME to exist.
wait_proc() { # name seconds
	local i
	for ((i = 0; i < $2 * 2; i++)); do
		pgrep -x "$1" > /dev/null && return 0
		sleep 0.5
	done
	return 1
}

# Wait up to N seconds for System Events to see a window of the process NAME.
wait_window() { # name seconds
	local i count end=$((SECONDS + $2 + 10))
	for ((i = 0; i < $2 * 2 && SECONDS < end; i++)); do
		count=$(lim 10 osascript -e "tell application \"System Events\" to tell process \"$1\" to count windows" 2> /dev/null)
		[ -n "$count" ] && [ "$count" -gt 0 ] 2> /dev/null && return 0
		sleep 0.5
	done
	return 1
}

# Quit NAME: Cmd-Q through System Events, then the quit event, then a kill. Prints how it ended.
quit_app() { # name
	local i
	lim 10 osascript -e "tell application \"System Events\" to tell process \"$1\" to set frontmost to true" \
		-e 'delay 0.3' -e 'tell application "System Events" to keystroke "q" using command down' > /dev/null 2>&1
	for ((i = 0; i < 10; i++)); do pgrep -x "$1" > /dev/null || { echo "quit by Cmd-Q"; return 0; }; sleep 0.5; done
	lim 10 osascript -e "tell application \"$1\" to quit" > /dev/null 2>&1
	for ((i = 0; i < 10; i++)); do pgrep -x "$1" > /dev/null || { echo "quit by the quit event"; return 0; }; sleep 0.5; done
	pkill -x "$1"
	sleep 1
	echo "killed"
}

# lim N COMMAND...: at most N seconds (macOS has no timeout(1)): perl's alarm ends it.
lim() { perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$@"; }

# ax_script WHAT: the AppleScript on stdin, at most 40 s. Its result on stdout; what it logs (the
# errors of its reads, the number of elements) and its own failure go to stderr and the summary,
# never into the result, which the checks search.
ax_script() {
	local code=0
	lim "${AX_LIM:-40}" osascript 2> "$REL/ax.err" || code=$?
	[ $code = 0 ] || echo "osascript: exit $code" >> "$REL/ax.err"
	[ ! -s "$REL/ax.err" ] || sed "s/^/- $1: /" "$REL/ax.err" | tee -a "$SUMMARY" >&2
	return $code
}

# The values of the static texts of window 1 of NAME, one a line (System Events, the real AX tree).
ax_texts() { # name
	ax_script ax_texts <<APPLESCRIPT
set errs to {}
set bad to 0
tell application "System Events"
	tell process "$1"
		set out to {}
		set els to entire contents of window 1
		repeat with e in els
			try
				if role of e is "AXStaticText" then set end of out to (value of e as text)
			on error m number n
				set bad to bad + 1
				if (count of errs) < 3 then set end of errs to (n as text) & " " & m
			end try
		end repeat
		set n to count of els
	end tell
end tell
log (n as text) & " elements, " & (bad as text) & " failed reads"
repeat with m in errs
	log m as text
end repeat
set AppleScript's text item delimiters to linefeed
return out as text
APPLESCRIPT
}

# Press the button TITLE of window 1 of NAME (AXPress).
ax_press() { # name title
	ax_script ax_press <<APPLESCRIPT
set errs to {}
set bad to 0
tell application "System Events"
	tell process "$1"
		set els to entire contents of window 1
		repeat with e in els
			try
				if role of e is "AXButton" and title of e is "$2" then
					perform action "AXPress" of e
					return "pressed $2"
				end if
			on error m number n
				set bad to bad + 1
				if (count of errs) < 3 then set end of errs to (n as text) & " " & m
			end try
		end repeat
		set n to count of els
	end tell
end tell
log (n as text) & " elements, " & (bad as text) & " failed reads"
repeat with m in errs
	log m as text
end repeat
return "no button $2"
APPLESCRIPT
}

# Replace the text of the first text field of window 1 of NAME by typing.
ax_type() { # name text
	ax_script ax_type <<APPLESCRIPT
set errs to {}
set bad to 0
tell application "System Events"
	tell process "$1"
		set frontmost to true
		set els to entire contents of window 1
		repeat with e in els
			try
				if role of e is "AXTextField" then
					set focused of e to true
					delay 0.3
					keystroke "a" using command down
					keystroke "$2"
					return "typed"
				end if
			on error m number n
				set bad to bad + 1
				if (count of errs) < 3 then set end of errs to (n as text) & " " & m
			end try
		end repeat
		set n to count of els
	end tell
end tell
log (n as text) & " elements, " & (bad as text) & " failed reads"
repeat with m in errs
	log m as text
end repeat
return "no text field"
APPLESCRIPT
}

prep() { # app
	local app=$1 src=examples/macos/$1/assets note_icon=""
	scripts/macos.sh build "$app" || return 1
	# Today only about has assets/icon.png and `bundle` needs it: on the runner, give the others
	# that icon so every example can be bundled (a stand-in, only in this job's checkout).
	if [ ! -f "$src/icon.png" ]; then
		mkdir -p "$src"
		cp examples/macos/about/assets/icon.png "$src/icon.png"
		note_icon=" (icon stand-in: no $src/icon.png)"
	fi
	scripts/macos.sh bundle "$app" || return 1
	echo "prep $app: bundled$note_icon" | tee -a "$REL/prep.log"
}

smoke() { # app [bundle]
	local app=$1 name bundle code=0 timing
	name=$(bundle_name "$app")
	bundle=${2:-$ROOT/$OUT/$name.app}
	[ -d "$bundle" ] || { note "| $app | **FAIL** | no bundle | |"; return 1; }
	rm -f "${REL:?}/${app:?}.out" "${REL:?}/${app:?}.err"
	# `open -W` waits for the app, which quits after its first turn (BOINK_TIMING=1); 40 s at most.
	perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 40 \
		open -W --env BOINK_TIMING=1 --stdout "$ROOT/$REL/$app.out" --stderr "$ROOT/$REL/$app.err" "$bundle" || code=$?
	pkill -x "$name" 2> /dev/null
	timing=$(grep -m1 '^boink-timing:' "$REL/$app.err" 2> /dev/null | cut -c1-90)
	if [ "$code" = 0 ] && [ -n "$timing" ]; then
		note "| $app | pass | open exit 0 | \`$timing\` |"
	else
		note "| $app | **FAIL** | open exit $code | ${timing:-no boink-timing line} |"
		log show --last 3m --style compact --predicate "process == \"$name\"" 2> /dev/null | tail -30 > "$REL/$app.log.txt"
		ls -t ~/Library/Logs/DiagnosticReports 2> /dev/null | grep -i "$name" | head -3 >> "$REL/$app.log.txt"
		return 1
	fi
}

# A small Swift tool: the window number of the first on-screen window of a process, for screencapture -l.
windowid() { # name
	if [ ! -x "$REL/windowid" ]; then
		cat > "$REL/windowid.swift" <<'SWIFT'
import CoreGraphics
import Foundation
let name = CommandLine.arguments[1]
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list where (w[kCGWindowOwnerName as String] as? String) == name && (w[kCGWindowLayer as String] as? Int) == 0 {
	print(w[kCGWindowNumber as String] as? Int ?? 0)
	break
}
SWIFT
		swiftc -O "$REL/windowid.swift" -o "$REL/windowid" > "$REL/windowid.build" 2>&1 || return 1
	fi
	"$REL/windowid" "$1"
}

shot() { # app
	local app=$1 name bundle wid ended
	name=$(bundle_name "$app")
	bundle=$ROOT/$OUT/$name.app
	[ -d "$bundle" ] || { note "| $app | **FAIL**: no bundle | |"; return 1; }
	open "$bundle"
	if ! wait_proc "$name" 10; then
		note "| $app | **FAIL**: the process did not start | |"
		return 1
	fi
	sleep 3
	wid=$(windowid "$name" 2> /dev/null)
	if [ -n "$wid" ] && screencapture -x -o -l "$wid" "$REL/$app.png" 2> /dev/null && [ -s "$REL/$app.png" ]; then
		:
	else
		screencapture -x "$REL/$app.png" 2> /dev/null
		wid="${wid:-none}, **FAIL**: full screen instead of the window"
		bad=1
	fi
	ended=$(quit_app "$name")
	note "| $app | window ${wid:-none}, $(du -k "$REL/$app.png" 2> /dev/null | cut -f1) KB | $ended |"
	[ "$ended" != killed ] || bad=1
	return $bad
}

# `defaults read` of a store into the summary and into `stored`; whether its laps are there (0), it was
# read or has no such domain and they are not (1), or it could not be read (2).
read_laps() { # id
	local code=0
	stored=$(defaults read "$1" 2>&1) || code=$?
	printf '```\n%s\n```\n' "$(printf '%s\n' "$stored" | head -20)" | tee -a "$SUMMARY"
	if [ $code -ne 0 ]; then
		case $stored in *"does not exist"*) return 1 ;; *) return 2 ;; esac
	fi
	case $stored in *laps*=*) return 0 ;; *) return 1 ;; esac
}

stopwatch() {
	local id=dev.boink.Stopwatch bundle=$ROOT/$OUT/Stopwatch.app texts said code stored=
	note "### UserDefaults across two launches (Stopwatch.app, $id)"
	[ -d "$bundle" ] || { wrong "no $bundle"; return 1; }
	press() { # launch title
		said=$(ax_press Stopwatch "$2")
		note "- $1: $said"
		[ "$said" = "pressed $2" ] || wrong "$1: $2 was not pressed"
	}
	quit() { # launch
		said=$(quit_app Stopwatch)
		note "- $1: $said"
		[ "$said" != killed ] || wrong "$1: the app did not quit"
	}
	defaults delete "$id" > /dev/null 2>&1
	note "- before launch 1, \`defaults read $id\`:"
	code=0; read_laps "$id" || code=$?
	[ $code = 1 ] || wrong "laps are stored before launch 1, or the store could not be read"
	# Launch 1: Start, Lap, quit with Cmd-Q.
	open "$bundle" || wrong "launch 1: open failed"
	opened Stopwatch "launch 1"
	press "launch 1" Start
	sleep 1.5
	press "launch 1" Lap
	sleep 0.5
	quit "launch 1"
	note "- after launch 1, \`defaults read $id\`:"
	read_laps "$id" || wrong "no laps stored after launch 1"
	# Launch 2: the lap comes back.
	open "$bundle" || wrong "launch 2: open failed"
	opened Stopwatch "launch 2"
	texts=$(ax_texts Stopwatch)
	note "- launch 2 static texts: $(printf '%s' "$texts" | tr '\n' '|')"
	case $texts in *"Lap 1:"*) note "- **persisted: Lap 1 is shown after the second launch**" ;; *) wrong "not persisted: no Lap 1 in the second launch" ;; esac
	quit "launch 2"
	# Seeded: a store written from outside shows at the start.
	defaults delete "$id" > /dev/null 2>&1
	defaults write "$id" boinkStorage -dict laps 50 || wrong "seeded run: defaults write failed"
	open "$bundle" || wrong "seeded run: open failed"
	opened Stopwatch "seeded run"
	texts=$(ax_texts Stopwatch)
	note "- seeded (laps 50) static texts: $(printf '%s' "$texts" | tr '\n' '|')"
	case $texts in *"Lap 1: 0:00.50"*) note "- **seeded value read: Lap 1: 0:00.50**" ;; *) wrong "seeded value not shown" ;; esac
	# Reset clears the key.
	press "seeded run" Reset
	sleep 0.5
	quit "seeded run"
	note "- after Reset, \`defaults read $id\`:"
	code=0; read_laps "$id" || code=$?
	[ $code = 1 ] || wrong "Reset left the laps in the store, or the store could not be read"
	defaults delete "$id" > /dev/null 2>&1
	return $bad
}

ats() {
	local name bundle port dir=$ROOT/$REL/ats-www pid texts host=boink-ats.test url want
	name=$(bundle_name http_fetch)
	bundle=$ROOT/$OUT/$name.app
	note "### App Transport Security ($name.app)"
	[ -d "$bundle" ] || { wrong "no $bundle"; return 1; }
	note "- NSAppTransportSecurity in Info.plist: $(plutil -extract NSAppTransportSecurity raw "$bundle/Contents/Info.plist" 2>&1 | head -1)"
	mkdir -p "$dir"
	echo "hello from the ATS check" > "$dir/hello.txt"
	port=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
	(cd "$dir" && exec python3 -I -m http.server "$port" --bind 127.0.0.1 > "$ROOT/$REL/ats-server.log" 2>&1) &
	pid=$!
	sleep 1
	echo "127.0.0.1 $host" | sudo tee -a /etc/hosts > /dev/null
	for url in "http://127.0.0.1:$port/hello.txt" "http://$host:$port/hello.txt"; do
		open "$bundle" || wrong "$url: open failed"
		opened "$name" "$url"
		note "- type $url: $(ax_type "$name" "$url")"
		sleep 0.5
		note "- press Fetch: $(ax_press "$name" Fetch)"
		sleep 3
		texts=$(ax_texts "$name")
		note "- static texts after Fetch: \`$(printf '%s' "$texts" | tr '\n' '|' | cut -c1-400)\`"
		# The IP literal is fetched (the body shows); ATS refuses the host name (NETWORK shows).
		case $url in *"$host"*) want=NETWORK ;; *) want="hello from the ATS check" ;; esac
		case $texts in *"$want"*) ;; *) wrong "$url: no '$want' in the window" ;; esac
		screencapture -x "$REL/ats-$(printf '%s' "$url" | tr -c 'A-Za-z0-9' '_').png" 2> /dev/null
		quit_app "$name" > /dev/null
	done
	sudo sed -i '' "/ $host\$/d" /etc/hosts
	kill "$pid" 2> /dev/null
	note "- expected: the IP literal passes, the host name shows NETWORK with an ATS message (the plist has no exception)"
	return $bad
}

# spctl's answer about a bundle, on one line.
assess() { # app
	local text code=0
	text=$(lim 10 spctl --assess --type execute -vv "$1" 2>&1) || code=$?
	printf '%s (exit %s)' "$(printf '%s' "$text" | tr '\n' ' ')" "$code"
}

# The on-screen windows: a line "PID LAYER OWNER" each. wins_build makes the tool.
wins_build() {
	cat > "$REL/wins.swift" <<'SWIFT'
import CoreGraphics
import Foundation
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list {
    print("\(w[kCGWindowOwnerPID as String] as? Int ?? 0) \(w[kCGWindowLayer as String] as? Int ?? 0) \(w[kCGWindowOwnerName as String] as? String ?? "?")")
}
SWIFT
	lim 60 swiftc -O "$REL/wins.swift" -o "$REL/wins" > "$REL/wins.build.log" 2>&1
}

# The processes of About.app: a line "PID STATE PATH" each, by the program's path, whatever directory
# the bundle runs from (Gatekeeper may move a quarantined one).
about_procs() {
	lim 5 ps -axww -o pid=,stat=,comm= | grep '/About\.app/Contents/MacOS/About$'
}

# The pids of those that have a window.
about_windows() {
	local pid rest wins
	wins=$(lim 5 "$REL/wins")
	about_procs | while read -r pid rest; do
		! printf '%s\n' "$wins" | grep -q "^$pid 0 " || printf '%s ' "$pid"
	done
}

# End every process of the bundle: at most 12 s; whether none is left.
about_end() {
	local i pid rest
	about_procs | while read -r pid rest; do kill -9 "$pid" 2> /dev/null; done
	for i in 1 2; do
		[ -n "$(about_procs)" ] || return 0
		sleep 1
	done
	return 1
}

# Sum of the limits: 335 s, under the step's 7 minutes.
quarantine() {
	local src=$ROOT/$OUT/About.app dir=$ROOT/$REL/quarantine app code status old wins dialog shown i new pid rest
	note "### Quarantine and Gatekeeper (About.app, ad-hoc signed, not notarized)"
	[ -d "$src" ] || { wrong "no $src"; return 1; }
	rm -rf "${dir:?}"
	mkdir -p "$dir"
	app=$dir/About.app
	wins_build || { cat "$REL/wins.build.log"; wrong "the window list tool did not build"; return 1; }
	about_end || wrong "a process of About.app is left from before: $(about_procs | tr '\n' ' ')"
	# Each command is bounded: 142 stands for one that took its whole time (SIGALRM); `open` waits
	# while the Gatekeeper dialog is up.
	lim 15 ditto "$src" "$app" || wrong "ditto: exit $?"
	status=$(lim 5 spctl --status 2>&1) || status="$status (exit $?)"
	note "- spctl --status: $status"
	case $status in *enabled* | *disabled*) ;; *) wrong "spctl --status could not be read" ;; esac
	note "- spctl --assess, no quarantine flag: $(assess "$app")"
	lim 5 xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;" "$app" || wrong "the quarantine flag was not set"
	note "- quarantine set: \`$(lim 5 xattr -p com.apple.quarantine "$app")\`"
	note "- spctl --assess, quarantined: $(assess "$app")"
	lim 20 open "$app" > "$REL/quarantine-open.txt" 2>&1
	code=$?
	note "- open of the quarantined app: exit $code, it printed: $(tr '\n' ' ' < "$REL/quarantine-open.txt")"
	sleep 4
	# Decided by the windows: the app's own, or the dialog (a window of CoreServicesUIAgent). A process
	# of the app may exist and be held while the dialog is up.
	old=" $(about_procs | awk '{ printf "%s ", $1 }')"
	note "- its processes (pid, state, path): $(about_procs | tr '\n' ';')"
	wins=$(lim 5 "$REL/wins")
	dialog=$(printf '%s\n' "$wins" | grep -c ' CoreServicesUIAgent$')
	shown=$(about_windows)
	note "- windows on the screen: of the app: ${shown:-none}; of CoreServicesUIAgent: $dialog; all: $(printf '%s\n' "$wins" | tr '\n' ';')"
	lim 20 screencapture -x "$REL/quarantine-screen.png" 2> /dev/null || note "- screencapture: exit $?"
	case $status in
	*enabled*)
		if [ -n "$shown" ]; then
			wrong "Gatekeeper is on and the quarantined app shows a window"
		elif [ "$dialog" -gt 0 ]; then
			note "- **blocked: Gatekeeper's dialog is up and the app has no window**"
		else
			wrong "neither Gatekeeper's dialog nor a window of the app"
		fi
		;;
	*) note "- Gatekeeper is off: the dialog is not expected" ;;
	esac
	lim 25 log show --last 1m --style compact --predicate 'process == "syspolicyd" OR process == "CoreServicesUIAgent"' 2> /dev/null > "$REL/quarantine-log.txt" || note "- log show: exit $?"
	tail -15 "$REL/quarantine-log.txt" > "$REL/quarantine-syspolicyd.txt"
	rm -f "$REL/quarantine-log.txt"
	note "- syspolicyd and CoreServicesUIAgent log lines: $(wc -l < "$REL/quarantine-syspolicyd.txt" | tr -d ' ') (in the artifact)"
	# Every process of the bundle ends, and the dialog with its agent (launchd starts it again).
	pkill -x CoreServicesUIAgent
	about_end || wrong "a process of the quarantined app did not end: $(about_procs | tr '\n' ' ')"
	lim 10 xattr -dr com.apple.quarantine "$app" || wrong "xattr -dr: exit $?"
	lim 20 open "$app" || note "- second open: exit $?"
	new=
	for i in 1 2 3; do
		sleep 1
		new=$(about_windows)
		[ -z "$new" ] || break
	done
	note "- after \`xattr -dr com.apple.quarantine\`: processes $(about_procs | tr '\n' ';'), with a window: ${new:-none}"
	[ -n "$new" ] || wrong "after \`xattr -dr\`: no process of About.app has a window"
	for pid in $new; do
		case $old in *" $pid "*) wrong "after \`xattr -dr\`: process $pid is the one from before" ;; *) note "- **after \`xattr -dr\`: the app runs (new process $pid, with a window)**" ;; esac
	done
	about_end || wrong "About.app did not end"
	return $bad
}

# The accessibility tree from outside (a report): the bundle of each APP and, once, Apple's
# Calculator as the control, each read by scripts/macos-axprobe.swift and by the osascript functions
# above. The same answer from an app and the control is the client or the runner; a different one
# is ours. At most 175 s an app (open 20, process and window 45, probe 40, texts 40, quit 30).
axprobe() { # app...
	local app name target pid code got control= names=() codes=() i
	note "### Accessibility from outside ($*, control: Calculator)"
	[ $# -gt 0 ] || { wrong "axprobe: no app"; return 1; }
	lim 90 swiftc -O scripts/macos-axprobe.swift -o "$REL/axprobe" > "$REL/axprobe.build.log" 2>&1 || { cat "$REL/axprobe.build.log"; wrong "macos-axprobe.swift did not build"; return 1; }
	for app in "$@"; do names+=("$(bundle_name "$app")"); done
	for target in "${names[@]}" Calculator; do
		code=0
		got=none
		if [ "$target" != Calculator ] && [ ! -d "$ROOT/$OUT/$target.app" ]; then
			wrong "$target: no $ROOT/$OUT/$target.app"
		elif ! if [ "$target" = Calculator ]; then lim 20 open -a Calculator; else lim 20 open "$ROOT/$OUT/$target.app"; fi; then
			wrong "$target: open failed"
		else
			opened "$target" "$target" || true
			if pid=$(pgrep -x "$target"); then
				lim 40 "$REL/axprobe" "${pid%%$'\n'*}" > "$REL/axprobe-$target.log" 2>&1 || code=$?
				got=$code
				echo "== $target (exit $code)"
				sed 's/^/  /' "$REL/axprobe-$target.log"
				note "- $target: exit $code: $(grep -E '^(AXIsProcessTrusted|windows|elements|unnamed|failed reads|cut|verdict)' "$REL/axprobe-$target.log" | tr '\n' ';')"
				case $code in 0 | 1 | 3) ;; *) wrong "$target: the probe ended with $code" ;; esac
				note "- $target, System Events static texts: \`$(ax_texts "$target" | tr '\n' '|' | cut -c1-200)\`"
				note "- $target, $(quit_app "$target")"
			else
				wrong "$target: no process"
			fi
		fi
		if [ "$target" = Calculator ]; then control=$got; else codes+=("$got"); fi
	done
	for ((i = 0; i < ${#names[@]}; i++)); do
		name=${names[i]}
		case ${codes[i]}/$control in
		0/0) note "- **$name and the control show their controls to another process**" ;;
		1/0) note "- **$name shows no control and Calculator does: ours**" ;;
		0/1 | 1/1) note "- **the control shows none either: not a fault of $name by this probe**" ;;
		3/3) note "- **the client is not trusted: no statement about $name**" ;;
		*) note "- **incomplete (${codes[i]}, control $control): no statement about $name**" ;;
		esac
	done
	return $bad
}

# One key to NAME from outside, then what another process reads: the focused element's role, value,
# title and description, and the title and state of the first two items of the Edit menu (Undo,
# Redo), one line with "; " between. At most 12 s. The key goes out only when NAME is frontmost.
key_read() { # name applescript-of-the-key
	AX_LIM=12 ax_script "key_read" <<APPLESCRIPT
on line1(t)
	set AppleScript's text item delimiters to {linefeed, return, tab}
	set p to text items of t
	set AppleScript's text item delimiters to "\\\\n"
	set t to p as text
	set AppleScript's text item delimiters to ""
	return t
end line1
set out to ""
tell application "System Events"
	if frontmost of process "$1" is false then
		set frontmost of process "$1" to true
		delay 0.4
	end if
	if frontmost of process "$1" is false then error "not frontmost, the key was not sent"
	$2
	delay 0.4
	tell process "$1"
		set v to "<unread>"
		set d to ""
		try
			set f to value of attribute "AXFocusedUIElement"
			set d to (value of attribute "AXRole" of f) as text
			try
				set d to d & " title=" & ((value of attribute "AXTitle" of f) as text)
			end try
			try
				set d to d & " description=" & ((value of attribute "AXDescription" of f) as text)
			end try
			try
				set v to (value of attribute "AXValue" of f) as text
			on error m number n
				log (n as text) & " value: " & m
			end try
		on error m number n
			log (n as text) & " focused element: " & m
		end try
		repeat with i from 1 to 2
			try
				set e to menu item i of menu 1 of menu bar item "Edit" of menu bar 1
				set out to out & "; item " & (i as text) & " \"" & (name of e) & "\" enabled " & (enabled of e as text)
			on error m number n
				log (n as text) & " Edit item " & (i as text) & ": " & m
			end try
		end repeat
	end tell
end tell
return "value=[" & my line1(v) & "]; focus " & my line1(d) & out
APPLESCRIPT
}

# The first element of ROLE in the window of NAME takes the focus, or ("press" DESCRIPTION) is pressed.
key_focus() { # name role press|focus description
	local act='set focused of e to true'
	[ "$3" = focus ] || act='perform action "AXPress" of e'
	AX_LIM=20 ax_script "key_focus $2" <<APPLESCRIPT
tell application "System Events"
	tell process "$1"
		set frontmost to true
		set els to entire contents of window 1
		repeat with e in els
			try
				if role of e is "$2" and ("$4" is "" or (value of attribute "AXDescription" of e) is "$4") then
					$act
					return "done"
				end if
			on error m number n
				log (n as text) & " " & m
			end try
		end repeat
	end tell
end tell
return "no $2 $4"
APPLESCRIPT
}

# What undo and redo must give after "milk" was typed: Cmd-A, C, X, V, V, Z, Z, Z, then Shift-Cmd-Z
# three times (a value after each; the first is after the typing), and the Edit menu's Undo and Redo
# items, enabled (T) or not (F), after each. Run 46784672366 gave these, from outside, in Todos and
# Gallery; TextEdit's Edit menu was the same.
KEYS_WANT='[milk][milk][milk][][milk][milkmilk][milk][][milk][][milk][milkmilk]'
KEYS_MENU='TF TF TF TF TF TF TT TT TT TT TT TF '

# The keys and the Tabs of one app, at most 180 s after its launch; its values go into `values`,
# its Edit menu's states into `menus`. The Tabs are a report: their rows fail nothing.
keys_app() { # name role
	local name=$1 role=$2 end=$((SECONDS + 180)) row key script k got
	values=
	menus=
	row() { # label applescript [report]
		if [ $SECONDS -ge $end ]; then [ -n "${3:-}" ] && note "- $name, $1: the limit of 180 s" || wrong "$name: $1: the limit of 180 s"; return 1; fi
		got=$(key_read "$name" "$2") || { [ -n "${3:-}" ] && note "- $name, $1: not read" || wrong "$name: $1: not read"; return 1; }
		note "- $name, $1: \`$got\`"
	}
	if [ "$role" = AXTextArea ] && [ "$name" = Gallery ]; then
		got=$(key_focus "$name" AXRadioButton press Text)
		note "- $name, the Text page: $got"
		[ "$got" = "done" ] || { wrong "$name: the Text page was not opened"; return 1; }
		sleep 0.5
	fi
	got=$(key_focus "$name" "$role" focus "")
	note "- $name, focus of the first $role: $got"
	[ "$got" = "done" ] || { wrong "$name: no focus"; return 1; }
	for k in m i l k; do row "type $k" "keystroke \"$k\"" || return 1; done
	while :; do
		menus=$menus$(printf '%s\n' "$got" | sed -n 's/.*item 1 "[^"]*" enabled \([a-z]*\); item 2 "[^"]*" enabled \([a-z]*\).*/\1\2/p' | sed 's/true/T/g; s/false/F/g')' '
		got=${got#value=}
		values=$values${got%%]*}]
		key=$(printf '%s\n' a c x v v z z z Z Z Z | sed -n "$(($(printf %s "$values" | tr -cd ']' | wc -c)))p")
		[ -n "$key" ] || break
		case $key in
		Z) row "Shift-Cmd-Z" 'keystroke "z" using {command down, shift down}' || return 1 ;;
		*) row "Cmd-$key" "keystroke \"$key\" using command down" || return 1 ;;
		esac
	done
	key_focus "$name" "$role" focus "" > /dev/null
	for k in 1 2 3 4 5 6 7 8; do row "Tab $k" 'key code 48' report || return 0; done
}

# Whether VALUES and MENUS are a right undo and redo whatever was typed (the control's test: TextEdit
# may correct the text): three undos step back, three redos step forward to where they began, and
# the Edit menu's items are enabled as KEYS_MENU says.
keys_law() { # values menus
	local v=() x
	while IFS= read -r x; do v+=("${x#[}"); done < <(printf '%s\n' "${1#[}" | tr ']' '\n' | sed '$d')
	[ ${#v[@]} = 12 ] && [ "$2" = "$KEYS_MENU" ] && [ "${v[6]}" != "${v[5]}" ] && [ "${v[7]}" != "${v[6]}" ] &&
		[ "${v[9]}" = "${v[7]}" ] && [ "${v[10]}" = "${v[6]}" ] && [ "${v[11]}" = "${v[5]}" ]
}

# What the rows say, gated: undo and redo of NAME are right only when its values are KEYS_WANT and its
# Edit menu KEYS_MENU, and the control is right by keys_law. A wrong control is "harness", wrong; a
# right control and a wrong app is "ours", wrong.
keys_verdict() { # name values menus control-values control-menus
	if [ -z "$2" ] || [ -z "$4" ] || [ "$(printf %s "$2$4" | tr -cd ']' | wc -c | tr -d ' ')" != 24 ] || [[ $2$4 == *"<unread>"* ]]; then
		wrong "$1: no statement (an incomplete sequence)"
	elif ! keys_law "$4" "$5"; then
		wrong "$1: harness: TextEdit's undo and redo are not right: \`$4\`, menus \`$5\`; no statement about $1"
	elif [ "$2" = "$KEYS_WANT" ] && [ "$3" = "$KEYS_MENU" ]; then
		note "- **$1: undo and redo behave (TextEdit, the control, too)**"
	else
		wrong "$1: OURS: TextEdit behaves and $1 does not: \`$2\`, menus \`$3\`; wanted \`$KEYS_WANT\`, \`$KEYS_MENU\`"
	fi
}

# Undo, redo and Tab as a user's keys, on the release bundles and, as the control, TextEdit (an empty
# plain text file, its process ended without a save). Undo and redo gate (keys_verdict); the Tabs are
# a report. At most 300 s an app: open 20, process and window 45, keys 180 and the last 12, focus 40.
# Tab has no control: TextEdit's text takes it.
keysprobe() {
	local name role bundle text=$ROOT/$REL/keysprobe.txt values menus todos= gallery= control= tm= gm= cm= pid
	note "### Keys from outside: undo, redo, Tab (Todos, Gallery, control: TextEdit)"
	: > "$text"
	for name in Todos Gallery TextEdit; do
		role=AXTextArea
		[ $name != Todos ] || role=AXTextField
		bundle=$ROOT/$OUT/$name.app
		values=
		menus=
		if [ $name = TextEdit ]; then
			lim 20 open -a TextEdit "$text" || { wrong "$name: open failed"; continue; }
		else
			[ -d "$bundle" ] || { wrong "$name: no $bundle"; continue; }
			lim 20 open "$bundle" || { wrong "$name: open failed"; continue; }
		fi
		if opened $name $name; then keys_app $name $role || true; fi
		case $name in Todos) todos=$values tm=$menus ;; Gallery) gallery=$values gm=$menus ;; *) control=$values cm=$menus ;; esac
		# Ended, not quit: TextEdit would ask for, or write, a save.
		for pid in $(pgrep -x $name); do kill -9 "$pid"; done
	done
	keys_verdict Todos "$todos" "$tm" "$control" "$cm"
	keys_verdict Gallery "$gallery" "$gm" "$control" "$cm"
	return $bad
}

# Wait up to N seconds until the static texts of NAME have the text WANT (a line of them). Prints the last texts.
wait_text() { # name want seconds
	local i end=$((SECONDS + $3))
	texts=
	for ((i = 0; i < $3 * 2 && SECONDS < end; i++)); do
		texts=$(ax_texts "$1")
		case $texts in *"$2"*) return 0 ;; esac
		sleep 0.5
	done
	return 1
}

# `held` or `free`: whether another process can take the flock of a lock file now.
lock_state() { # path
	python3 -I -c '
import fcntl, os, sys
fd = os.open(sys.argv[1], os.O_RDONLY)
try:
    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    print("free")
except OSError:
    print("held")
' "$1" 2> /dev/null || echo "no file"
}

# ST9 and ST10 on the release host (no test host keeps the defaults or takes a flock file): Sync.app.
# ST9: a write of the app's defaults by another process (`defaults write`) reaches the nodes of its keys, in
# the standard defaults and in the suite of BOINK_STORAGE_SUITE; both keys of one write change in one go.
# ST10: the lock files of `io.exclusive!` are `flock` files under Application Support; another process
# cannot take a held one; a canceled waiter takes nothing.
sync() {
	local id=dev.boink.Sync bundle=$ROOT/$OUT/Sync.app suite=dev.boink.sync-suite said lock state
	lock="$HOME/Library/Application Support/boink-app/boink-locks/k.lock"
	note "### ST9 (UserDefaults of another process) and ST10 (flock files), Sync.app"
	[ -d "$bundle" ] || { wrong "no $bundle"; return 1; }
	defaults delete "$id" > /dev/null 2>&1
	defaults delete "$suite" > /dev/null 2>&1
	rm -rf "$HOME/Library/Application Support/boink-app/boink-locks"
	# One run per store: the standard defaults, then the suite.
	for run in standard suite; do
		if [ $run = standard ]; then
			open "$bundle" || wrong "$run: open failed"
			domain=$id
		else
			open --env BOINK_STORAGE_SUITE=$suite "$bundle" || wrong "$run: open failed"
			domain=$suite
		fi
		opened Sync "$run"
		texts=$(ax_texts Sync)
		case $texts in *"a: "*) ;; *) wrong "$run: the window has no text a" ;; esac
		defaults write "$domain" boinkStorage -dict a from-outside
		if wait_text Sync "a: from-outside" 10; then
			note "- **$run: another process's write reached the node of \`a\` (no restart)**"
		else
			wrong "$run: \`defaults write $domain\` did not reach the node of a in 10 s; texts: $(printf '%s' "$texts" | tr '\n' '|')"
		fi
		# Two keys in one write: both nodes change.
		defaults write "$domain" boinkStorage -dict a first b second
		if wait_text Sync "b: second" 10 && case $texts in *"a: first"*) true ;; *) false ;; esac; then
			note "- **$run: one write of two keys changed both nodes**"
		else
			wrong "$run: the write of a and b did not change both nodes; texts: $(printf '%s' "$texts" | tr '\n' '|')"
		fi
		# The app's own write: stored, and shown, with the other key kept.
		said=$(ax_press Sync "Set a")
		sleep 1
		note "- $run: $said; defaults: \`$(defaults read "$domain" boinkStorage 2>&1 | tr -d '\n ' | cut -c1-120)\`"
		case $(defaults read "$domain" boinkStorage 2>&1) in *'a = one'*'b = second'* | *'b = second'*'a = one'*) ;; *) wrong "$run: the app's own write is not in the defaults" ;; esac
		texts=$(ax_texts Sync)
		case $texts in *"a: one"*"b: second"*) note "- **$run: the app's own write shows, and no change comes back from it**" ;; *) wrong "$run: after its own write the texts are $(printf '%s' "$texts" | tr '\n' '|')" ;; esac
		# BL1: the block of "b" and "Inner" removed and mounted again has a new handle; its button and its
		# storage subscription (SourceKey of the new block) still work.
		ax_press Sync "Hide inner" > /dev/null
		sleep 0.5
		ax_press Sync "Show inner" > /dev/null
		sleep 0.5
		ax_press Sync Inner > /dev/null
		wait_text Sync "taps: 1" 10 && note "- **$run: a block mounted again takes a click**" || wrong "$run: Inner did not count after the block was mounted again; texts: $(printf '%s' "$texts" | tr '\n' '|')"
		defaults write "$domain" boinkStorage -dict a one b remounted
		wait_text Sync "b: remounted" 10 && note "- **$run: the storage subscription of the block mounted again fires**" || wrong "$run: the node of b did not hear another process after its block was mounted again; texts: $(printf '%s' "$texts" | tr '\n' '|')"
		if [ $run = standard ]; then
			# ST10 on the first run: a hold, a waiter, a flock from outside.
			said=$(ax_press Sync Hold)
			wait_text Sync "log: holding" 10 || wrong "Hold: the task did not take the lock"
			state=$(lock_state "$lock")
			note "- Hold: $said; lock file \`$lock\`: $state"
			[ "$state" = held ] || wrong "the lock file is not held by the app ($state)"
			ax_press Sync Wait > /dev/null
			sleep 1
			ax_press Sync "Stop waiting" > /dev/null
			sleep 0.5
			ax_press Sync Release > /dev/null
			sleep 1.5
			texts=$(ax_texts Sync)
			state=$(lock_state "$lock")
			note "- after Release (the waiter canceled while it polled): lock $state, texts $(printf '%s' "$texts" | tr '\n' '|' | cut -c1-200)"
			[ "$state" = free ] || wrong "after Release the lock is $state"
			case $texts in *"got"*) wrong "a canceled waiter took the lock" ;; esac
			ax_press Sync Section > /dev/null
			wait_text Sync "again: ok" 10 && note "- **Section: a nested take failed at once, the second take after the first section ended**" || wrong "Section did not end with again: ok"
			state=$(lock_state "$lock")
			[ "$state" = free ] || wrong "after Section the lock is $state"
		fi
		said=$(quit_app Sync)
		note "- $run: $said"
		[ "$said" != killed ] || wrong "$run: the app did not quit"
	done
	defaults delete "$id" > /dev/null 2>&1
	defaults delete "$suite" > /dev/null 2>&1
	return $bad
}

# RT13: Nav.app with the URL scheme `boinknav://`: the bundle's Info.plist is registered with LaunchServices
# (lsregister, no dialog), a link opens the app (a cold launch: the link is the route of its first turn),
# and a link while it runs is a push the app hears.
deeplink() {
	local scheme=boinknav bundle=$ROOT/$OUT/Nav.app ls=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
	note "### RT13 deep links (Nav.app, $scheme://)"
	prep nav > /dev/null 2>&1 || { wrong "nav was not built"; return 1; }
	URL_SCHEME=$scheme scripts/macos.sh bundle nav > "$REL/deeplink-bundle.log" 2>&1 || { wrong "bundle nav with URL_SCHEME=$scheme failed"; return 1; }
	note "- Info.plist scheme: \`$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$bundle/Contents/Info.plist" 2>&1)\`; plutil -lint: $(plutil -lint "$bundle/Contents/Info.plist" 2>&1)"
	"$ls" -f "$bundle" || wrong "lsregister -f failed"
	if "$ls" -dump 2> /dev/null | grep -q "$scheme:"; then
		note "- **LaunchServices lists the scheme $scheme:**"
	else
		wrong "LaunchServices does not list the scheme $scheme: after lsregister"
	fi
	pkill -x Nav 2> /dev/null
	sleep 1
	# Cold launch by a link.
	lim 20 open "$scheme://posts/3?x=1" || wrong "open of the link failed"
	if opened Nav "cold launch" && wait_text Nav "/posts/3?x=1 at 0 seen 0" 10; then
		note "- **cold launch: the app opened at /posts/3?x=1**"
	else
		wrong "cold launch: texts $(printf '%s' "${texts:-$(ax_texts Nav)}" | tr '\n' '|')"
	fi
	# A link while it runs: one instance, a push the app hears.
	lim 20 open "$scheme://other/9" || wrong "open of the second link failed"
	if wait_text Nav "/other/9 at 1 seen 1" 10; then
		note "- **while running: the link is a push (/other/9 at 1, heard once)**"
	else
		wrong "while running: texts $(printf '%s' "$texts" | tr '\n' '|')"
	fi
	[ "$(pgrep -x Nav | wc -l | tr -d ' ')" = 1 ] || wrong "more than one process of Nav"
	# A dropped link changes nothing.
	lim 20 open "$scheme://user@host/x" || true
	sleep 1.5
	texts=$(ax_texts Nav)
	case $texts in *"/other/9 at 1 seen 1"*) note "- **a link with a user in it is dropped**" ;; *) wrong "a dropped link changed the route: $(printf '%s' "$texts" | tr '\n' '|')" ;; esac
	note "- $(quit_app Nav)"
	return $bad
}

# `boink bundle` on the Mac: what tests/boink/macos_bundle checks with stand-ins, with the real tools.
# A copy of About with `sandbox` in its Build.roc: the entitlements of the signature, a launch in
# the sandbox, and the stop of the host after a signature that lost them.
bundle_sandboxed() { # dir
	local dir=$1 src=$ROOT/examples/macos/sandboxed-check b=Sandboxed.app code=0
	rm -rf "${src:?}"
	cp -R "$ROOT/examples/macos/about" "$src"
	printf '%s\n' \
		'app [build] { pf: platform "../../../platforms/plugin/main.roc", plugin: "../../../packages/plugin/main.roc" }' \
		'import plugin.Build' 'import plugin.MacBundle' \
		'build : Build' 'build = Build.{ macos: MacBundle.none.sandbox([Network]) }' > "$src/Build.roc"
	(cd "$dir" && "$ROOT/zig-out/bin/boink" bundle --roc="${ROC:-$ROOT/tools/roc/roc}" --name=Sandboxed "$src/app.roc")
	code=$?
	rm -rf "${src:?}"
	[ $code = 0 ] || { wrong "bundle-cli: the sandboxed bundle failed"; return 1; }
	codesign -d --entitlements - --xml "$dir/$b" 2> /dev/null | grep -q 'com.apple.security.network.client' ||
		wrong "bundle-cli: the signature has not the entitlement"
	smoke sandboxed "$dir/$b" || bad=1
	codesign --force --sign - "$dir/$b" || { wrong "bundle-cli: cannot sign again"; return 1; }
	# BOINK_STEPS: a driven run shows no alert.
	code=0
	BOINK_STEPS=none "$dir/$b/Contents/MacOS/Sandboxed" 2> "$dir/sandbox.err" || code=$?
	[ $code = 1 ] && grep -q 'asks for the App Sandbox' "$dir/sandbox.err" ||
		wrong "bundle-cli: the app without its sandbox did not stop (exit $code)"
}

# `--notarize` with the real ditto. The runner has no Apple secrets and no Developer ID
# certificate, so `codesign` and `xcrun` are stand-ins.
bundle_notarized() { # dir
	local dir=$1
	mkdir -p "$dir/stand-ins"
	printf '#!/bin/sh\nexit 0\n' > "$dir/stand-ins/codesign"
	printf '#!/bin/sh\n[ "$2" != submit ] || echo '\''{"id":"0","status":"Accepted"}'\''\n' > "$dir/stand-ins/xcrun"
	chmod +x "$dir"/stand-ins/*
	(cd "$dir" && PATH=$dir/stand-ins:$PATH BOINK_NOTARY_PROFILE=none "$ROOT/zig-out/bin/boink" bundle \
		--roc="${ROC:-$ROOT/tools/roc/roc}" --name=Zipped --sign=stand-in --notarize "$ROOT/examples/macos/about/app.roc") ||
		{ wrong "bundle-cli: --notarize failed"; return 1; }
	ditto -x -k "$dir/Zipped.zip" "$dir/unzipped" && [ -x "$dir/unzipped/Zipped.app/Contents/MacOS/Zipped" ] ||
		wrong "bundle-cli: the zip has not the app"
}

# The usage text of a Build.roc (MacBundle.microphone_usage) in Info.plist, and the entitlements of
# the signature: none for an ad-hoc signature with no `sandbox`, else the sandbox and the microphone.
bundle_usage() { # dir
	local dir=$1 src=$ROOT/examples/macos/voice_memo copy=$ROOT/examples/macos/voice_memo-sandbox-check b code=0 got
	local text="Voice Memo records your memos."
	rm -rf "${copy:?}"
	cp -R "$src" "$copy"
	printf '%s\n' \
		'app [build] { pf: platform "../../../platforms/plugin/main.roc", plugin: "../../../packages/plugin/main.roc" }' \
		'import plugin.Build' 'import plugin.MacBundle' \
		'build : Build' "build = Build.{ macos: MacBundle.none.microphone_usage(\"$text\").sandbox([Microphone]) }" > "$copy/Build.roc"
	(cd "$dir" &&
		"$ROOT/zig-out/bin/boink" bundle --roc="${ROC:-$ROOT/tools/roc/roc}" --name=VoiceMemo "$src/app.roc" &&
		"$ROOT/zig-out/bin/boink" bundle --roc="${ROC:-$ROOT/tools/roc/roc}" --name=VoiceMemoSandboxed "$copy/app.roc") || code=$?
	rm -rf "${copy:?}"
	[ $code = 0 ] || { wrong "bundle-cli: a voice_memo bundle failed"; return 1; }
	for b in VoiceMemo.app VoiceMemoSandboxed.app; do
		got=$(plutil -extract NSMicrophoneUsageDescription raw "$dir/$b/Contents/Info.plist")
		[ "$got" = "$text" ] || wrong "bundle-cli: the microphone usage text of $b is '$got'"
		codesign --verify --strict "$dir/$b" || wrong "bundle-cli: the signature of $b does not hold"
	done
	got=$(codesign -d --entitlements - --xml "$dir/VoiceMemo.app" 2> /dev/null)
	case $got in *com.apple.security*) wrong "bundle-cli: VoiceMemo.app has entitlements: $got" ;; esac
	got=$(codesign -d --entitlements - --xml "$dir/VoiceMemoSandboxed.app" 2> /dev/null)
	for b in com.apple.security.app-sandbox com.apple.security.device.audio-input; do
		case $got in *"<key>$b</key>"*) ;; *) wrong "bundle-cli: VoiceMemoSandboxed.app has no $b" ;; esac
	done
}

bundle_cli() {
	local dir=$ROOT/$REL/bundle-cli src=$ROOT/examples/macos/about b=About.app pass
	bad=0
	rm -rf "${dir:?}"
	mkdir -p "$dir"
	cd "$dir" || return 1
	# Twice: the second run replaces the bundle of the first.
	for pass in 1 2; do
		"$ROOT/zig-out/bin/boink" bundle --roc="${ROC:-$ROOT/tools/roc/roc}" --url-scheme=boink-about --version=1.2.3 "$src/app.roc" || { wrong "bundle-cli: run $pass failed"; return 1; }
	done
	plutil -lint "$b/Contents/Info.plist" || wrong "bundle-cli: Info.plist is no plist"
	plutil -p "$b/Contents/Info.plist" | grep -q '"boink-about"' || wrong "bundle-cli: the URL scheme boink-about is not in Info.plist"
	[ "$(plutil -extract CFBundleIdentifier raw "$b/Contents/Info.plist")" = dev.boink.About ] || wrong "bundle-cli: the identifier"
	[ -x "$b/Contents/MacOS/About" ] || wrong "bundle-cli: no program"
	diff -r "$src/assets" "$b/Contents/Resources/assets" || wrong "bundle-cli: the assets differ"
	iconutil -c iconset "$b/Contents/Resources/AppIcon.icns" -o check.iconset && [ -f check.iconset/icon_512x512@2x.png ] || wrong "bundle-cli: the icon has no 1024 px image"
	codesign --verify --strict --verbose=2 "$b" || wrong "bundle-cli: the signature does not hold"
	[ -z "$(find . -maxdepth 1 -name '.*.partial-*')" ] || wrong "bundle-cli: a .partial directory is left"
	cd "$ROOT" || return 1
	smoke about "$dir/$b" || bad=1
	bundle_sandboxed "$dir" || bad=1
	bundle_notarized "$dir" || bad=1
	bundle_usage "$dir" || bad=1
	[ $bad = 0 ] && note "- bundle-cli: pass"
	return $bad
}

case ${1:-} in
bundle-cli) bundle_cli ;;
keysprobe) keysprobe ;;
axprobe) shift; axprobe "$@" ;;
prep) prep "$2" ;;
smoke) smoke "$2" ;;
shot) shot "$2" ;;
stopwatch) stopwatch ;;
ats) ats ;;
quarantine) quarantine ;;
sync) sync ;;
deeplink) deeplink ;;
*) sed -n '2,/^# Needs/p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
