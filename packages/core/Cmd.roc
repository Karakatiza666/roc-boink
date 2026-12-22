import Ctx

## The capability of the `do` of a `<boink:effect>` (docs/EFFECT_DESIGN.md 4, 6): commands
## that end at once (a port send, a focus, a log line, a navigation). It has no task
## functions (`run!`, `latest!`, `first!`, `spawn!`, `root`, `at`) and no model, so a
## `do`, and each script function it gives its `Cmd` to, cannot start a task or write the
## model: the compiler refuses it. A reply (`after!`) runs on nothing and the host does
## no refresh for it. `Router.push!` and the other router commands take a `Cmd` as well.
Cmd :: { ctx : Ctx({}) }.{

	## The `Cmd` of a handler's `Ctx`: boink makes it for `do`. Each reply that it sends
	## first tells the host that the reply is quiet (`Ctx.say!` kind 15): the host drops it
	## when it is due, with no call and no refresh.
	of : Ctx(s) -> Cmd
	of = |ctx| {
		ctx: {
			send!: |q|
				match q {
					Reply(e, _) => {
						(ctx.say!)(15, "", "")
						(ctx.send!)(Reply(e, |_| |s, _, _| s))
					}
					Task(_) => {}
				},
			say!: ctx.say!,
			access!: |_, _| crash "a Cmd runs no tasks",
		},
	}

	## Run `reply` after `ms` milliseconds. It runs on nothing: the model stays as it is.
	after! : Cmd, U64, ({} -> {}) => {}
	after! = |c, ms, reply| Ctx.after!(c.ctx, ms, reply)

	## Run `reply` `ms` milliseconds after the last call with this `key` (`Ctx.debounce!`).
	debounce! : Cmd, Str, U64, ({} -> {}) => {}
	debounce! = |c, key, ms, reply| Ctx.debounce!(c.ctx, key, ms, reply)

	## Cancel the task or the waiting `debounce!` with this key (`Ctx.cancel!`).
	cancel! : Cmd, Str => {}
	cancel! = |c, key| Ctx.cancel!(c.ctx, key)

	## A line on the console (`Ctx.log!`).
	log! : Cmd, Str => {}
	log! = |c, text| Ctx.log!(c.ctx, text)

	## Send `value` to port `name` (`Ctx.port_send!`).
	port_send! : Cmd, Str, Str => {}
	port_send! = |c, name, value| Ctx.port_send!(c.ctx, name, value)

	## Open the `<dialog>` at `selector` as a modal (`Ctx.show_modal!`).
	show_modal! : Cmd, Str => {}
	show_modal! = |c, selector| Ctx.show_modal!(c.ctx, selector)

	## Close the `<dialog>` at `selector` (`Ctx.close_modal!`).
	close_modal! : Cmd, Str => {}
	close_modal! = |c, selector| Ctx.close_modal!(c.ctx, selector)

	## Move the focus to the first match of `selector` (`Ctx.focus!`).
	focus! : Cmd, Str => {}
	focus! = |c, selector| Ctx.focus!(c.ctx, selector)

	## Move the focus to the last match of `selector` (`Ctx.focus_last!`).
	focus_last! : Cmd, Str => {}
	focus_last! = |c, selector| Ctx.focus_last!(c.ctx, selector)

	## Scroll a lazy `{#each}` so that a row shows (`Ctx.scroll_to!`).
	scroll_to! : Cmd, Str, [Key(Str), Index(U64)], [Start, Center, End, Nearest] => {}
	scroll_to! = |c, selector, target, align| Ctx.scroll_to!(c.ctx, selector, target, align)

	## Release a captured pointer (`Ctx.release_pointer!`).
	release_pointer! : Cmd, U64 => {}
	release_pointer! = |c, id| Ctx.release_pointer!(c.ctx, id)

	## End the pointer lock (`Ctx.unlock_pointer!`).
	unlock_pointer! : Cmd => {}
	unlock_pointer! = |c| Ctx.unlock_pointer!(c.ctx)
}
