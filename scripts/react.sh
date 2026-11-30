#!/usr/bin/env bash
# The reactivity records of the specs (docs/BOINK_SPECS.md 17.5, RT1c). A spec's `expect-react`
# checkpoints print `react "NAME" KIND N` lines on each runner; their counts are in one record
# per spec, DIR/NAME.react beside DIR/NAME.scm (a TSV: a row per checkpoint and kind, a column
# per runner), which only `update` writes.
#
#   scripts/react.sh check  [--runner R]... [--out DIR] [--output FILE] [--record FILE] [SPEC...]
#       compare the outputs of the last spec gate runs (or of DIR, a gate's work directory, or
#       FILE, one output) with the records: one line per changed cell, then a summary line.
#       Exit 1 on any change but a drop of a count its checkpoint marks `:at-most`.
#   scripts/react.sh update [--allow-worse] [--runner R]... [--out DIR] [--output FILE] [SPEC...]
#       write the records from those outputs (with --runner, only its column) and print the
#       changes; a worse count is refused without --allow-worse, a broken law or check always.
#   scripts/react.sh run    --label L [--runner R]... [SPEC...]
#       run the spec gates (each runner its own capped job, one at a time) and keep their
#       outputs in .tmp/react/L/.
#   scripts/react.sh diff   A B [--tsv] [--runner R]... [SPEC...]
#       the change lines from label A to label B (`rec`: the records); exit 0.
#   scripts/react.sh compare REV_A REV_B [--keep] [--runner R]... [SPEC...]
#       a worktree of each revision, `run` in each, then `diff`.
#   scripts/react.sh show   SPEC [--where]
#       the spec with its recorded counts after each checkpoint; --where adds the `boink
#       explain` positions of each hole bucket.
#
# R: native web desktop dvui dvui-walk. The program is scripts/react.py.
exec python3 -I "$(dirname "$0")/react.py" "$@"
