// The page side of `shpc dev` (docs/SHPC_DESIGN.md 12.1, D1). dev.mjs adds it to the page as
// /__shpc/dev.js?build=N; a release page does not have it. It listens to /__shpc/events:
//   hello  {build, error}  a page of an older build loads again; else show the error, if any
//   reload {build}         a new good build: load the page again (level 1, the state is lost)
//   fail   {text}          a build failed: show its report over the page; the page keeps running
// The overlay is a child of <html>, after <body>, so it is not in the app's DOM.
const build = Number(new URL(import.meta.url).searchParams.get('build'));
const events = new EventSource('/__shpc/events');

function show(text) {
  let box = document.getElementById('shpc-dev-overlay');
  if (!text) return box?.remove();
  if (!box) {
    box = document.createElement('div');
    box.id = 'shpc-dev-overlay';
    box.style.cssText =
      'position:fixed;left:0;right:0;bottom:0;max-height:45vh;overflow:auto;z-index:2147483647;' +
      'margin:0;padding:12px 16px;background:#1e1e1ef2;color:#f4f4f4;border-top:4px solid #e5484d;' +
      'font:13px/1.4 ui-monospace,monospace;white-space:pre-wrap;box-sizing:border-box';
    document.documentElement.appendChild(box);
  }
  box.textContent = `shpc dev: the build failed. The page runs the last good build.\n\n${text}`;
}

events.addEventListener('hello', (e) => {
  const s = JSON.parse(e.data);
  if (s.build !== build) location.reload();
  else show(s.error);
});
events.addEventListener('reload', (e) => {
  if (JSON.parse(e.data).build !== build) location.reload();
});
events.addEventListener('fail', (e) => {
  const { text } = JSON.parse(e.data);
  console.error(`shpc dev: build failed\n${text}`);
  show(text);
});
