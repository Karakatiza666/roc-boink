#!/usr/bin/env bash
# Checks of the RELEASE bundles of the macOS platform, read from outside (platforms/macos/README.md,
# "Runner checks"). The release build has no test hooks, so each check reads what a user could read:
# the process's exit status, its stderr, the unified log, `defaults`, System Events (osascript),
# `screencapture`. Run on the macOS runner (job `releases`); it needs a logged-in GUI session.
# Every command writes its findings to .tmp/release/summary.md (the job summary) and returns 1 when the
# result is wrong or missing (an app that was never built is missing). The workflow decides which
# commands gate the job (smoke, stopwatch) and which only warn (shot, ats, quarantine).
#
#   scripts/macos-release.sh prep APP     build APP, bundle it (an icon stand-in when it has none)
#   scripts/macos-release.sh smoke APP    open the bundle with BOINK_TIMING=1 (it quits after turn 1)
#   scripts/macos-release.sh shot APP     open it, capture its window, quit it
#   scripts/macos-release.sh stopwatch    UserDefaults across two launches of Stopwatch.app
#   scripts/macos-release.sh ats          App Transport Security of HttpFetch.app (a local server)
#   scripts/macos-release.sh quarantine   About.app with a quarantine flag: spctl, open
#
# Needs: scripts/macos.sh host (the release build) and zig build boink done first.
set -u
export LC_ALL=C
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
OUT=.tmp/macos
REL=.tmp/release
SUMMARY=$REL/summary.md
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

bundle_name() { # app: about_tpl is About
	local name=${1%_tpl}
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
	local i count
	for ((i = 0; i < $2 * 2; i++)); do
		count=$(osascript -e "tell application \"System Events\" to tell process \"$1\" to count windows" 2> /dev/null)
		[ -n "$count" ] && [ "$count" -gt 0 ] 2> /dev/null && return 0
		sleep 0.5
	done
	return 1
}

# Quit NAME: Cmd-Q through System Events, then the quit event, then a kill. Prints how it ended.
quit_app() { # name
	local i
	osascript -e "tell application \"System Events\" to tell process \"$1\" to set frontmost to true" \
		-e 'delay 0.3' -e 'tell application "System Events" to keystroke "q" using command down' > /dev/null 2>&1
	for ((i = 0; i < 10; i++)); do pgrep -x "$1" > /dev/null || { echo "quit by Cmd-Q"; return 0; }; sleep 0.5; done
	osascript -e "tell application \"$1\" to quit" > /dev/null 2>&1
	for ((i = 0; i < 10; i++)); do pgrep -x "$1" > /dev/null || { echo "quit by the quit event"; return 0; }; sleep 0.5; done
	pkill -x "$1"
	sleep 1
	echo "killed"
}

# The values of the static texts of window 1 of NAME, one a line (System Events, the real AX tree).
ax_texts() { # name
	osascript <<APPLESCRIPT 2>&1
tell application "System Events"
	tell process "$1"
		set out to {}
		repeat with e in (entire contents of window 1)
			try
				if role of e is "AXStaticText" then set end of out to (value of e as text)
			end try
		end repeat
	end tell
end tell
set AppleScript's text item delimiters to linefeed
return out as text
APPLESCRIPT
}

# Press the button TITLE of window 1 of NAME (AXPress).
ax_press() { # name title
	osascript <<APPLESCRIPT 2>&1
tell application "System Events"
	tell process "$1"
		repeat with e in (entire contents of window 1)
			try
				if role of e is "AXButton" and title of e is "$2" then
					perform action "AXPress" of e
					return "pressed $2"
				end if
			end try
		end repeat
	end tell
end tell
return "no button $2"
APPLESCRIPT
}

# Replace the text of the first text field of window 1 of NAME by typing.
ax_type() { # name text
	osascript <<APPLESCRIPT 2>&1
tell application "System Events"
	tell process "$1"
		set frontmost to true
		repeat with e in (entire contents of window 1)
			try
				if role of e is "AXTextField" then
					set focused of e to true
					delay 0.3
					keystroke "a" using command down
					keystroke "$2"
					return "typed"
				end if
			end try
		end repeat
	end tell
end tell
return "no text field"
APPLESCRIPT
}

prep() { # app
	local app=$1 src=examples/macos/$1/assets note_icon=""
	scripts/macos.sh build "$app" || return 1
	# Today only about_tpl has assets/icon.png and `bundle` needs it: on the runner, give the others
	# that icon so every example can be bundled (a stand-in, only in this job's checkout).
	if [ ! -f "$src/icon.png" ]; then
		mkdir -p "$src"
		cp examples/macos/about_tpl/assets/icon.png "$src/icon.png"
		note_icon=" (icon stand-in: no $src/icon.png)"
	fi
	scripts/macos.sh bundle "$app" || return 1
	echo "prep $app: bundled$note_icon" | tee -a "$REL/prep.log"
}

smoke() { # app
	local app=$1 name bundle code=0 timing
	name=$(bundle_name "$app")
	bundle=$ROOT/$OUT/$name.app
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
	defaults write "$id" boink.storage -dict laps 50 || wrong "seeded run: defaults write failed"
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
	name=$(bundle_name http_fetch_tpl)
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

quarantine() {
	local src=$ROOT/$OUT/About.app dir=$ROOT/$REL/quarantine app code status
	note "### Quarantine and Gatekeeper (About.app, ad-hoc signed, not notarized)"
	[ -d "$src" ] || { wrong "no $src"; return 1; }
	rm -rf "${dir:?}"
	mkdir -p "$dir"
	app=$dir/About.app
	ditto "$src" "$app"
	status=$(spctl --status 2>&1)
	note "- spctl --status: $status"
	case $status in *enabled* | *disabled*) ;; *) wrong "spctl --status could not be read" ;; esac
	note "- spctl --assess, no quarantine flag: $(spctl --assess --type execute -vv "$app" 2>&1 | tr '\n' ' ')"
	xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;" "$app" || wrong "the quarantine flag was not set"
	note "- quarantine set: \`$(xattr -p com.apple.quarantine "$app")\`"
	note "- spctl --assess, quarantined: $(spctl --assess --type execute -vv "$app" 2>&1 | tr '\n' ' ')"
	open "$app" 2>&1 | tee -a "$SUMMARY"
	code=${PIPESTATUS[0]}
	sleep 6
	if pgrep -x About > /dev/null; then
		note "- open of the quarantined app: exit $code, About **is running** after 6 s"
		case $status in *enabled*) wrong "Gatekeeper is on and the quarantined app runs" ;; esac
		pkill -x About
	else
		note "- open of the quarantined app: exit $code, About **is not running** after 6 s (a dialog may wait)"
	fi
	log show --last 1m --style compact --predicate 'process == "syspolicyd" OR process == "CoreServicesUIAgent"' 2> /dev/null | tail -15 > "$REL/quarantine-syspolicyd.txt"
	screencapture -x "$REL/quarantine-screen.png" 2> /dev/null
	note "- syspolicyd and CoreServicesUIAgent log lines: $(wc -l < "$REL/quarantine-syspolicyd.txt" | tr -d ' ') (in the artifact)"
	xattr -dr com.apple.quarantine "$app"
	open "$app"
	sleep 5
	if pgrep -x About > /dev/null; then note "- after \`xattr -dr com.apple.quarantine\`: About **is running**"; pkill -x About; else wrong "after \`xattr -dr\`: About is not running"; fi
	return $bad
}

case ${1:-} in
prep) prep "$2" ;;
smoke) smoke "$2" ;;
shot) shot "$2" ;;
stopwatch) stopwatch ;;
ats) ats ;;
quarantine) quarantine ;;
*) sed -n '2,/^# Needs/p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
