# roc-spec runner for the Boink browser tests (from Joy's, licenses/joy/): runs tests/e2e/*_test.roc,
# then examples/**/*_test.roc (for example examples/todomvc/tests/), each as a
# standalone app with its own Chromium. Run from the repo root.
# Invoked by scripts/e2e-web.sh (zig build e2e-web), which builds the apps,
# starts platforms/web/www/serve.mjs and exports JOY_E2E_URL first.
# BOINK_E2E_ONLY (newline-separated paths, one part of tests/e2e/parts.txt) runs only those.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	spec: "https://github.com/niclas-ahden/roc-spec/releases/download/0.7.1/GXr8UJ7VDaJ8HYykmVYtTjLs7X4bZeE9YDTzAHoVXFJ9.tar.zst",
}

import pf.Cmd
import pf.Env
import pf.Http
import pf.OsStr
import pf.Path
import pf.Sleep
import pf.Stdout
import pf.Utc
import spec.Spec

# `only`: All, or Only(paths), the tests that list! shows (other entries pass).
hooks_for = |only| {
	new: Cmd.new,
	os_str: OsStr.from_str,
	# Leashed, so a test killed on timeout takes its descendants with it.
	spawn!: Cmd.Command.spawn_leashed!,
	poll!: Cmd.Child.poll!,
	wait!: Cmd.Child.wait!,
	kill!: Cmd.Child.kill!,
	close!: Cmd.Child.close!,
	path: Path.utf8,
	list!: |dir| Path.list!(dir).map_ok(|entries| entries.keep_if(|entry| shown(only, entry.display()))),
	print!: Stdout.line!,
	now!: Utc.now!,
	sleep!: Sleep.millis!,
	env_var!: Env.var_str!,
	http_send!: |request| Http.send!(request, {}),
}

shown = |only, name|
	match only {
		All => Bool.True
		Only(paths) => !name.ends_with("_test.roc") or paths.contains(name)
	}

config = {
	# WORKAROUND: roc-lang/roc#11442. With a warm module cache, `--opt=speed`
	# builds fail to link with `undefined symbol: roc__static_const_N`. Drop
	# `--no-cache` when fixed.
	test_command: ["roc", "--opt=speed", "--no-cache"],
	# Each test runs its own browser; two in flight keeps memory sane.
	max_workers: 2,
	worker_envs: |_index| [],
	before_each!: |_index| Ok({}),
	per_test_timeout_ms: 120_000,
	quiet: Bool.False,
	fail_fast: Bool.False,
}

main! = |_args| {
	only =
		match Env.var_str!(OsStr.from_str("BOINK_E2E_ONLY")) {
			Ok(text) => Only(text.split_on("\n").keep_if(|line| !line.is_empty()))
			Err(_) => All
		}
	hooks = hooks_for(only)
	shared = Spec.run!(hooks, "tests/e2e", config)?
	examples = Spec.run!(hooks, "examples", config)?
	results = shared.concat(examples)

	passed = results.count_if(|r| r.passed)
	total = results.len()

	Stdout.line!("${passed.to_str()}/${total.to_str()} browser tests passed")?

	# A path of the part that no listing showed would drop its test without a word.
	expected =
		match only {
			All => total
			Only(paths) => paths.len()
		}

	if total != expected {
		Stdout.line!("the part names ${expected.to_str()} tests, but ${total.to_str()} ran")?
	}

	if total > 0 and passed == total and total == expected {
		Ok({})
	} else {
		Err(BrowserTestsFailed)
	}
}

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
