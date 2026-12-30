// region.js: the web host of core `Region`, the formats of the user's region, from `Intl`.
// An add-on: runtime.js calls the page's importer, `await options.addons.region()`, the first time
// an app asks for them, then `region(files, prefix, root, module, signal)` (`signal` the end of the
// app instance), which returns the handler: `(200)` answers
// `Region.current!`, `(0, go)` is `<boink:region>`: it calls `go(wire)` at first and on each change
// of the languages, and gives the stop function. `boink build` puts it in a site only for a wasm
// that uses `Region`.
//
// The wire is one `key\tvalue` line for each fact, lists split by tabs (packages/core/Region.roc).
// The region is the browser's first language; digits are ASCII and the calendar is Gregorian, as
// core counts.
export function region(_files, _prefix, _root, _module, signal) {
  return (k, go) => {
    if (k === 200) return Promise.resolve([200, wire()]);
    let told;
    const send = () => {
      const now = wire();
      if (now !== told) go((told = now));
    };
    // In a task of its own: a `<boink:region>` that stops before it gets nothing.
    const first = setTimeout(send);
    addEventListener('languagechange', send, { signal });
    return () => {
      clearTimeout(first);
      removeEventListener('languagechange', send);
    };
  };
}

function wire() {
  // A language that `Intl` refuses (`C`) gives `en-US`.
  let locale;
  try {
    locale = new Intl.Locale(navigator.language);
  } catch {
    locale = new Intl.Locale('en-US');
  }
  const tag = `${locale.baseName}-u-ca-gregory-nu-latn`;
  const parts = (options, value) => new Intl.NumberFormat(tag, options).formatToParts(value);
  const part = (list, type) => list.find((p) => p.type === type)?.value ?? '';

  const number = parts({ useGrouping: true }, -1234567890.5);
  // The sizes of the groups, from the decimal sign: `3`, `3;2`, or `0` with no groups.
  const groups = number.filter((p) => p.type === 'integer').map((p) => p.value.length);
  const primary = groups.length > 1 ? groups.at(-1) : 0;
  const secondary = groups.length > 2 ? groups.at(-2) : primary;
  const percent = parts({ style: 'percent' }, 0.01)
    .map((p) => (p.type === 'integer' ? '#' : p.value))
    .join('');

  // A date or time format as a pattern of core: `y`, `M`, `d`, `h`, `H`, `m`, `a`, quoted text.
  // January 2 at 9:05: a padded month, day or hour shows.
  const date = new Date(Date.UTC(2028, 0, 2, 9, 5));
  const format = (options) => new Intl.DateTimeFormat(tag, { timeZone: 'UTC', ...options });
  // The names of the months inside a date (`мая`); where that is a number (`5月`), the name
  // alone.
  const months = (type) =>
    Array.from({ length: 12 }, (_, i) => {
      const day = new Date(Date.UTC(2028, i, 2));
      const name = part(format({ day: 'numeric', month: type }).formatToParts(day), 'month');
      return /^\d+$/.test(name) ? format({ month: type }).format(day) : name;
    });
  const long = months('long');
  const short = months('short');
  const pattern = (options) => {
    const f = format(options);
    const { hourCycle } = f.resolvedOptions();
    return f
      .formatToParts(date)
      .map(({ type, value }) => {
        const pad = value.length === 2 && value.startsWith('0');
        if (type === 'year') return value.length === 2 ? 'yy' : 'y';
        if (type === 'month') return /^\d+$/.test(value) ? (pad ? 'MM' : 'M') : value === long[0] && value !== short[0] ? 'MMMM' : 'MMM';
        if (type === 'day') return pad ? 'dd' : 'd';
        if (type === 'weekday') return 'EEE';
        if (type === 'hour') return (hourCycle?.startsWith('h1') ? 'h' : 'H').repeat(value.length);
        if (type === 'minute') return 'mm';
        if (type === 'dayPeriod') return 'a';
        return /[A-Za-z']/.test(value) ? `'${value.replace(/'/g, "''")}'` : value;
      })
      .join('');
  };
  const time = { timeStyle: 'short' };
  const period = (hour) => part(format({ ...time, hour12: true }).formatToParts(new Date(Date.UTC(2028, 0, 2, hour))), 'dayPeriod');
  // 2028-05-01 is a Monday.
  const weekdays = Array.from({ length: 7 }, (_, i) => format({ weekday: 'short' }).format(new Date(Date.UTC(2028, 4, 1 + i))));
  // Not in every browser; Monday without it.
  const week = locale.getWeekInfo?.() ?? locale.weekInfo;

  return Object.entries({
    id: [locale.baseName.replace(/-/g, '_')],
    decimal: [part(number, 'decimal')],
    group: [part(number, 'group')],
    grouping: [primary === secondary ? primary : `${primary};${secondary}`],
    minus: [part(number, 'minusSign')],
    percent: [percent],
    date_short: [pattern({ dateStyle: 'short' })],
    date_medium: [pattern({ dateStyle: 'medium' })],
    time: [pattern(time)],
    am: [period(1)],
    pm: [period(13)],
    months: long,
    months_short: short,
    weekdays_short: weekdays,
    first_weekday: [week?.firstDay ?? 1],
    offset_min: [-new Date().getTimezoneOffset()],
  })
    .map(([key, values]) => [key, ...values].join('\t'))
    .join('\n');
}
