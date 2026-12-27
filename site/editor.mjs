// The editor of a lesson: CodeMirror 6 in the place of the coloured code of a `<lesson-files>`
// (www/site.js, lessons.mjs). build.mjs makes www/editor.js of it. One view, and a state for each file, so
// a file keeps its selection, and later its edits, while another one is shown.
//
// The text and the colours are read from the page, so they are in it once. The colours are decorations
// with the classes of the samples (`.tok-k`, app.css), so they follow the theme with no work here.
// How the colours work once files can be edited: docs/design/docs-site-design.md, "The files of a lesson".
import { Compartment, EditorState, StateField } from '@codemirror/state';
import { Decoration, EditorView, lineNumbers } from '@codemirror/view';

const looks = EditorView.theme({
  // Where the panel has a height (lessons.mjs), the editor shrinks to it and scrolls.
  '&': { flex: '0 1 auto', minWidth: '0', minHeight: '0' },
  '&.cm-focused': { outline: 'none' },
  '&:has(.cm-content:focus-visible)': { outline: '2px solid currentColor', outlineOffset: '4px' },
  '.cm-content:focus-visible': { outline: 'none' },
  '.cm-scroller': { fontFamily: 'inherit', lineHeight: 'inherit' },
  '.cm-content, .cm-line': { padding: '0' },
  '.cm-gutters': { backgroundColor: 'var(--panel)', color: 'var(--syn-mark)', border: 'none' },
  '.cm-lineNumbers .cm-gutterElement': { boxSizing: 'border-box', width: 'var(--numbers)', minWidth: '0', padding: '0 var(--air) 0 0' },
});

// The text of a file and its colours, from its coloured code.
function read(code) {
  const marks = [];
  let at = 0;
  for (const n of code.childNodes) {
    const to = at + n.textContent.length;
    if (n.className) marks.push(Decoration.mark({ class: n.className }).range(at, to));
    at = to;
  }
  return { doc: code.textContent, marks: Decoration.set(marks) };
}

const colours = (marks) =>
  StateField.define({
    create: () => marks,
    update: (set, tr) => set.map(tr.changes),
    provide: (f) => EditorView.decorations.from(f),
  });

const locked = (on) => [EditorState.readOnly.of(on), EditorView.editable.of(!on)];

// Gives `show()`, for another open file; `lock(on)`, which makes the files read-only or not; `stop()`.
export function edit(host, { readOnly }) {
  const lock = new Compartment();
  const files = new Map();
  for (const pane of host.querySelectorAll('[data-name]')) {
    const { doc, marks } = read(pane.querySelector('code'));
    const state = EditorState.create({
      doc,
      extensions: [
        lineNumbers(),
        looks,
        colours(marks),
        EditorState.tabSize.of(2),
        lock.of(locked(readOnly)),
        // CodeMirror writes `class` of its element again at each change, so it must know these.
        EditorView.editorAttributes.of({ class: 'code font-mono text-small' }),
        EditorView.contentAttributes.of({ tabindex: '0', 'aria-label': `Source of ${pane.dataset.name}` }),
      ],
    });
    files.set(pane, { state, source: pane.querySelector('[data-source]'), left: 0, top: 0 });
  }
  const view = new EditorView();
  view.scrollDOM.classList.add('scroll-x');
  let now = null;
  // A pane that is hidden has lost its offsets, so they are kept here while it is shown.
  view.scrollDOM.addEventListener('scroll', () => {
    if (now && view.dom.offsetWidth) ({ scrollLeft: files.get(now).left, scrollTop: files.get(now).top } = view.scrollDOM);
  });
  // The coloured code comes back in the pane that the editor leaves.
  const leave = () => {
    if (!now) return;
    const f = files.get(now);
    f.state = view.state;
    f.source.hidden = false;
  };
  const show = () => {
    const pane = host.querySelector('[data-name][data-open]');
    if (pane === now) return;
    leave();
    now = pane;
    const f = files.get(pane);
    view.setState(f.state);
    f.left ||= f.source.scrollLeft;
    f.top ||= f.source.scrollTop;
    f.source.after(view.dom);
    f.source.hidden = true;
    // CodeMirror only estimates the height of the new lines until it has measured them, and an
    // estimate that is too low would cut the offset.
    const { left, top } = f;
    view.requestMeasure({ read: () => {}, write: () => view.scrollDOM.scrollTo(left, top) });
  };
  show();
  return {
    show,
    lock(on) {
      const effects = lock.reconfigure(locked(on));
      for (const [pane, f] of files) if (pane !== now) f.state = f.state.update({ effects }).state;
      view.dispatch({ effects });
    },
    stop() {
      leave();
      now = null;
      view.destroy();
    },
  };
}
