// JXA half of ax-check.sh (milestone M7, not run yet): `osascript -l JavaScript ax.js MODE PID`.
// Prints one line; throws (exit 1) on a failure. Elements are matched by title, description
// or value, as AccessKit may put a node's name in any of them.
function run(argv) {
	const mode = argv[0], pid = Number(argv[1]);
	const se = Application('System Events');
	const delay_ = (s) => delay(s);
	const until = (f, limit) => {
		const end = Date.now() + limit * 1000;
		for (;;) {
			try { const v = f(); if (v) return v; } catch (e) { /* not there yet */ }
			if (Date.now() > end) return null;
			delay_(0.2);
		}
	};
	const proc = until(() => { const ps = se.processes.whose({ unixId: pid }); return ps.length ? ps[0] : null; }, 15);
	if (!proc) throw new Error(`process ${pid} not visible to System Events in 15 s`);
	const named = (el) => [el.title(), el.description(), el.value()].map((x) => (x == null ? '' : String(x)));
	const all = (win) => win.entireContents();
	const find = (win, role, name) => all(win).find((e) => { try { return e.role() === role && named(e).includes(name); } catch (x) { return false; } });
	const texts = (win) => all(win).map((e) => { try { return e.role() === 'AXStaticText' ? named(e).join(' ') : ''; } catch (x) { return ''; } }).join(' ');
	const press = (e) => e.actions.byName('AXPress').perform();

	if (mode === 'counter') {
		const win = until(() => (proc.windows.length ? proc.windows[0] : null), 15);
		if (!win) throw new Error('counter: no window in 15 s');
		if (win.title() !== 'Shpadoinkle') throw new Error(`counter: window titled ${win.title()}, want Shpadoinkle`);
		const plus = until(() => find(win, 'AXButton', '+'), 10);
		if (!plus) throw new Error('counter: no AXButton +');
		if (!find(win, 'AXButton', '-')) throw new Error('counter: no AXButton -');
		press(plus); delay_(0.15); press(plus);
		if (!until(() => / 2( |$)|^2( |$)/.test(texts(win)), 8)) throw new Error(`counter: two AXPress of +: texts "${texts(win)}", want 2`);
		return 'counter: window title, AXButton + and -, AXPress twice, text 2';
	}
	if (mode === 'windows') {
		const titles = () => proc.windows().map((w) => w.title()).sort();
		if (!until(() => titles().length === 3, 15)) throw new Error(`windows: windows ${titles()}, want 3`);
		if (titles().join('|') !== 'Bare|Preferences|Windows (prefs open)') throw new Error(`windows: windows ${titles()}, want Bare, Preferences, Windows (prefs open)`);
		const prefs = proc.windows().find((w) => w.title() === 'Preferences');
		const done = until(() => find(prefs, 'AXButton', 'Done'), 5);
		if (!done) throw new Error('windows: no AXButton Done in Preferences');
		press(done);
		if (!until(() => !titles().includes('Preferences'), 8)) throw new Error('windows: AXPress of Done did not close Preferences');
		return 'windows: three windows by title, AXPress of Done closes Preferences';
	}
	throw new Error(`unknown mode ${mode}`);
}
