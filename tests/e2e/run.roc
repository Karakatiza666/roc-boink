# roc-spec runner for the Shpadoinkle browser tests: runs tests/e2e/*_test.roc,
# then examples/**/*_test.roc (for example examples/todomvc/tests/), each as a
# standalone app with its own Chromium. Run from the repo root.
# Invoked by scripts/e2e-shp.sh (zig build e2e), which builds the apps,
# starts platforms/shpadoinkle/www/serve.mjs and exports JOY_E2E_URL first.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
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

hooks = {
	new: Cmd.new,
	os_str: OsStr.from_str,
	# Leashed, so a test killed on timeout takes its descendants with it.
	spawn!: Cmd.Command.spawn_leashed!,
	poll!: Cmd.Child.poll!,
	wait!: Cmd.Child.wait!,
	kill!: Cmd.Child.kill!,
	close!: Cmd.Child.close!,
	path: Path.utf8,
	list!: Path.list!,
	print!: Stdout.line!,
	now!: Utc.now!,
	sleep!: Sleep.millis!,
	env_var!: Env.var_str!,
	http_send!: |request| Http.send!(request, {}),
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
	shared = Spec.run!(hooks, "tests/e2e", config)?
	examples = Spec.run!(hooks, "examples", config)?
	results = shared.concat(examples)

	passed = results.count_if(|r| r.passed)
	total = results.len()

	Stdout.line!("${passed.to_str()}/${total.to_str()} browser tests passed")?

	if total > 0 and passed == total {
		Ok({})
	} else {
		Err(BrowserTestsFailed)
	}
}
