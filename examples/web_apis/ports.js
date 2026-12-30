// The handlers of the app's outgoing ports (case `ports-init` of tests/e2e/web_apis.mjs). They
// write on `document.body`, which is outside the app's root.
export function ready(value) {
	document.body.dataset.ready = value;
}

export function echo(value) {
	document.body.dataset.echo = value;
}

export const double = (value) => String(Number(value) * 2);

let runs = 0;

export default (app) => app.sendPort('greet', `from ports.js, run ${++runs}`);
