// The page side of `boink dev` (docs/TEMPLATES_DESIGN.md 12.1, D1 and D2). dev.mjs adds it to the
// page as /__boink/dev.js?build=N; a release page does not have it. It listens to /__boink/events:
//   hello  {build, error, specs}  a page of an older build loads again; else show the error,
//                                  if any, and apply the specs, if any
//   reload {build}                 a new good build: load the page again (level 1, the state is lost)
//   fail   {text}                  a build failed: show its report over the page; the page keeps running
//   specs  {build, seq, data}      level 2: new markup with no build. The dev host (`dev_specs`)
//                                  builds the new op list and mounts the view again with its
//                                  model, so the state stays
// The overlay is a child of <html>, after <body>, so it is not in the app's DOM.
const build = Number(new URL(import.meta.url).searchParams.get('build'));
const events = new EventSource('/__boink/events');
let seq = 0;

function show(text, head = 'boink dev: the build failed. The page runs the last good build.') {
  let box = document.getElementById('boink-dev-overlay');
  if (!text) return box?.remove();
  if (!box) {
    box = document.createElement('div');
    box.id = 'boink-dev-overlay';
    box.style.cssText =
      'position:fixed;left:0;right:0;bottom:0;max-height:45vh;overflow:auto;z-index:2147483647;' +
      'margin:0;padding:12px 16px;background:#1e1e1ef2;color:#f4f4f4;border-top:4px solid #e5484d;' +
      'font:13px/1.4 ui-monospace,monospace;white-space:pre-wrap;box-sizing:border-box';
    document.documentElement.appendChild(box);
  }
  box.textContent = `${head}\n\n${text}`;
}

// The page's app (index.html sets window.app when its mount is done).
async function app() {
  for (let k = 0; k < 400 && !window.app; k++) await new Promise((r) => setTimeout(r, 5));
  return window.app;
}

async function applySpecs(s) {
  if (!s || s.build !== build || s.seq <= seq) return;
  seq = s.seq;
  const a = await app();
  if (!a?.devApply || !a.exports.dev_specs) {
    // Not the dev host (another platform): load the page again, as level 1.
    location.reload();
    return;
  }
  const bytes = new TextEncoder().encode(s.data);
  const ok = a.devApply((x) => {
    const p = x.js_alloc(bytes.length);
    new Uint8Array(x.memory.buffer, p, bytes.length).set(bytes);
    return x.dev_specs(p, bytes.length);
  });
  if (ok) {
    show('');
    console.info(`boink dev: markup ${s.seq} applied with no build (level 2)`);
  } else {
    show('The new markup does not fit the running build. Save the file again after a change of code, or restart boink dev.', 'boink dev: level 2 failed.');
  }
}

events.addEventListener('hello', (e) => {
  const s = JSON.parse(e.data);
  if (s.build !== build) location.reload();
  else {
    show(s.error);
    applySpecs(s.specs);
  }
});
events.addEventListener('reload', (e) => {
  if (JSON.parse(e.data).build !== build) location.reload();
});
events.addEventListener('fail', (e) => {
  const { text } = JSON.parse(e.data);
  console.error(`boink dev: build failed\n${text}`);
  show(text);
});
events.addEventListener('specs', (e) => applySpecs(JSON.parse(e.data)));
