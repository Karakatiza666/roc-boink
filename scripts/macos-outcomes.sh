#!/usr/bin/env bash
# The verdict of steps that run with continue-on-error (.github/workflows/macos.yml): each
# word is NAME=OUTCOME, OUTCOME being steps.ID.outcome of the workflow. A step that timed out
# is `failure`; one that never ran is `skipped` or empty. `success` passes, and `not-asked` (the
# workflow's word for a check that ci/macos-jobs does not select); everything else does not.
#
#   scripts/macos-outcomes.sh gate NAME=OUTCOME...   ::error for each, exit 1 if any
#   scripts/macos-outcomes.sh warn NAME=OUTCOME...   ::warning for each, exit 0
set -u
mode=${1:-}
case $mode in gate) word=error ;; warn) word=warning ;; *) sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 2 ;; esac
shift
[ $# -gt 0 ] || { echo "::error::macos-outcomes: no outcome to read"; exit 2; }
bad=0
for o in "$@"; do
	case ${o#*=} in
	success | not-asked) ;;
	*) echo "::$word::${o%%=*}: ${o#*=}"; bad=1 ;;
	esac
done
[ $mode = warn ] || exit $bad
