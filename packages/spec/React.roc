import Step
import Emit

## The counts of an `expect-react` checkpoint (docs/BOINK_SPECS.md 17, RT1b) for the runners
## written in Roc (native, web); the desktop and DVUI drivers print the same lines.
##
## A runner reads its counters before each action step (`Step.is_action`) and at the
## checkpoint; the window is the difference (`window`): a delta kind's count since the start
## of the last action step, a gauge's value at the checkpoint. The lines of a checkpoint
## (`lines`) follow its verdict line, one per kind in the order of `Step.react_kinds`:
##
## ```
## react "plus" calls 1
## react "plus" refused keys # TestHost has no engine counters
## react "plus" law ok
## react "plus" check ok
## react "plus" hole text all 1
## react "plus" mode at-most calls
## ```
##
## `refused KIND # reason` stands for a kind the runner cannot count (never a silent zero);
## a kind the spec skips (`:skip`) has no line; `law` and `check` are always there; the hole
## buckets (`hole KIND READS N`, the calls of each bucket with calls, in the order the runner
## gives) come after them; `mode at-most KIND...` ends a checkpoint with `:at-most`. The
## verdict compare (scripts/spec-verdict.sh) leaves these lines out of the shared golden;
## scripts/react.sh check holds them to the spec's record, DIR/NAME.react (BOINK_SPECS 17.5).
React := [].{

	## What a runner reads at one moment: each kind it counts with its value (a delta kind's
	## total since the start, a gauge's value now), the hole calls per bucket since the start
	## (or why it cannot count them), and the kinds it cannot count, each with its reason.
	Counts : { kinds : List((Str, U64)), holes : [Buckets(List((Str, U64))), NoBuckets(Str)], refused : List((Str, Str)) }

	## The checks at a checkpoint: the render law held, and the debug check (`Err(reason)`
	## when the runner has none).
	Checks : { law : Bool, check : Try(Bool, Str) }

	## The window from `base` (read before the last action step) to `now`: deltas
	## subtracted, gauges as `now` has them, buckets by name (those with no calls dropped).
	window : React.Counts, React.Counts -> React.Counts
	window = |base, now| {
		before = |k| base.kinds.find_first(|(n, _)| n == k).map_ok(|(_, v)| v) ?? 0
		gauge = |k| Step.react_kinds.any(|r| r.name == k and r.gauge)
		kinds = now.kinds.map(|(k, v)| if (gauge(k)) (k, v) else (k, v.minus_saturated(before(k))))
		holes = match (base.holes, now.holes) {
			(Buckets(b), Buckets(n)) =>
				Buckets(
					n.map(|(k, v)| (k, v.minus_saturated(b.find_first(|(m, _)| m == k).map_ok(|(_, w)| w) ?? 0))).keep_if(|(_, v)| v > 0),
				)
			(_, other) => other
		}
		{ kinds, holes, refused: now.refused }
	}

	## Nothing counted yet: the base of the first window (the start, the mount included).
	zero : React.Counts
	zero = { kinds: [], holes: Buckets([]), refused: [] }

	## The `react` lines of checkpoint `cp` with the window's counts and the checks.
	lines : { name : Str, at_most : List(Str), skip : List(Str) }, React.Counts, React.Checks -> List(Str)
	lines = |cp, counts, checks| {
		head = "react ${Emit.quote(cp.name)}"
		ok = |b| if (b) "ok" else "broken"
		refused_line = |k, why| "${head} refused ${k} # ${why}"
		kinds = Step.react_kinds.keep_if(|r| r.name != "holes" and !cp.skip.contains(r.name)).map(
			|r|
				match counts.kinds.find_first(|(n, _)| n == r.name) {
					Ok((_, v)) => "${head} ${r.name} ${v.to_str()}"
					Err(_) =>
						match counts.refused.find_first(|(n, _)| n == r.name) {
							Ok((_, why)) => refused_line(r.name, why)
							Err(_) => refused_line(r.name, "this runner does not read it")
						}
				},
		)
		law = ["${head} law ${ok(checks.law)}"]
		check = match checks.check {
			Ok(b) => ["${head} check ${ok(b)}"]
			Err(why) => [refused_line("check", why)]
		}
		holes =
			if cp.skip.contains("holes") {
				[]
			} else {
				match counts.holes {
					Buckets(bs) => bs.map(|(k, v)| "${head} hole ${k} ${v.to_str()}")
					NoBuckets(why) => [refused_line("holes", why)]
				}
			}
		mode = if (cp.at_most.is_empty()) [] else ["${head} mode at-most ${Str.join_with(cp.at_most, " ")}"]
		kinds.concat(law).concat(check).concat(holes).concat(mode)
	}

	## The hole buckets of an engine's text (`KIND READS\tN` lines, as the check host's
	## `stat_all(16)` gives them).
	buckets : Str -> List((Str, U64))
	buckets = |text|
		text.split_on("\n").keep_oks(
			|l|
				match l.split_on("\t") {
					[k, n] =>
						match U64.from_str(n) {
							Ok(v) => Ok((k, v))
							Err(_) => Err(NotABucket)
						}
					_ => Err(NotABucket)
				},
		)
}

# ------------------------------------------------------------------ tests

## The window: deltas subtracted, a gauge as now, buckets by name; the lines in kind order, a
## skipped kind left out, a refused kind named, the mode last.
expect {
	base = { kinds: [("calls", 4), ("blocks", 2), ("writes", 1)], holes: Buckets([("text all", 3)]), refused: [] }
	now = { kinds: [("calls", 7), ("blocks", 1), ("writes", 1)], holes: Buckets([("keys rows", 1), ("text all", 5)]), refused: [("keys", "no keys here")] }
	w = React.window(base, now)
	got = React.lines({ name: "a \"b\"", at_most: ["calls"], skip: ["ix", "awaits", "settles", "updates", "starts", "cancels", "ends", "running"] }, w, { law: Bool.True, check: Err("no check") })
	got
		== [
			"react \"a \\\"b\\\"\" calls 3",
			"react \"a \\\"b\\\"\" refused keys # no keys here",
			"react \"a \\\"b\\\"\" writes 0",
			"react \"a \\\"b\\\"\" blocks 1",
			"react \"a \\\"b\\\"\" law ok",
			"react \"a \\\"b\\\"\" refused check # no check",
			"react \"a \\\"b\\\"\" hole keys rows 1",
			"react \"a \\\"b\\\"\" hole text all 2",
			"react \"a \\\"b\\\"\" mode at-most calls",
		]
}

expect React.buckets("keys rows\t1\ntext rows#\t9\n") == [("keys rows", 1), ("text rows#", 9)]
