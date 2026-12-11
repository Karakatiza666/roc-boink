// The tables of a js-framework-benchmark run (scripts/jfb.sh table). A run is one file
// perf/runs/<date>-jfb-<commit7>.tsv: the medians, and the conditions in its header
// (docs/BOINK_BENCHMARKS.md 3 and 4). The script makes that file from the harness's result
// files, or reads one with --from. Each table is made from the text of the run file, so the
// two ways give the same tables.
//
//   node scripts/jfb-table.mjs JFB_DIR PIN [--readme|--check] [--from FILE] -- NAME...
//
//   NAME           a name of frameworks/keyed/. Not used with --from: the file names its frameworks
//   --from FILE    read the run file FILE. The result files are not read, and no file is written
//                  in perf/runs
//   --readme       write the short table into docs/DEVELOPING.md between the `jfb-table` marks, and the
//                  full table into perf/jfb/README.md between the `jfb-full-table` marks
//   --check        write nothing into the two READMEs: stop when a table between the marks is
//                  not the table of the run
//
// A result file is webdriver-ts/results/NAME[-vVERSION]-keyed_BENCHMARK.json:
// { framework, benchmark, type, values: { total|script|paint|DEFAULT: { median, ... } } }.
// A table is of one commit: scripts/jfb.sh bench keeps the commit of the result files in
// results/.boink-commit, and a line for each run in results/.boink-slots (the job slots it
// held) and results/.boink-browser (its browser).
import fs from 'node:fs';
import zlib from 'node:zlib';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

const root = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const [jfb, pin, ...rest] = process.argv.slice(2);
const opts = rest.slice(0, rest.indexOf('--'));
const readme = opts.includes('--readme');
const check = opts.includes('--check');
const from = opts.includes('--from') ? opts[opts.indexOf('--from') + 1] : undefined;
const fail = (m) => {
  console.error(`jfb-table: ${m}`);
  process.exit(1);
};
if (opts.includes('--from') && (!from || from.startsWith('--'))) fail('--from needs a run file of perf/runs');

// id, row label, value key, unit, group
const ROWS = [
  ['01_run1k', 'Create 1,000 rows', 'total', 'ms', 'cpu'],
  ['02_replace1k', 'Replace all 1,000 rows', 'total', 'ms', 'cpu'],
  ['03_update10th1k_x16', 'Update each 10th row of 1,000 (16 times)', 'total', 'ms', 'cpu'],
  ['04_select1k', 'Select a row', 'total', 'ms', 'cpu'],
  ['05_swap1k', 'Swap 2 rows of 1,000', 'total', 'ms', 'cpu'],
  ['06_remove-one-1k', 'Remove a row', 'total', 'ms', 'cpu'],
  ['07_create10k', 'Create 10,000 rows', 'total', 'ms', 'cpu'],
  ['08_create1k-after1k_x2', 'Append 1,000 rows to 1,000', 'total', 'ms', 'cpu'],
  ['09_clear1k_x8', 'Clear 1,000 rows (8 times)', 'total', 'ms', 'cpu'],
  ['21_ready-memory', 'Memory after the page load', 'DEFAULT', 'MB', 'memory'],
  ['22_run-memory', 'Memory with 1,000 rows', 'DEFAULT', 'MB', 'memory'],
  ['25_run-clear-memory', 'Memory after 5 cycles of create and clear', 'DEFAULT', 'MB', 'memory'],
  ['41_size-uncompressed', 'Page size, not compressed', 'DEFAULT', 'kB', 'size'],
  ['42_size-compressed', 'Page size, compressed', 'DEFAULT', 'kB', 'size'],
  ['43_first-paint', 'First paint', 'DEFAULT', 'ms', 'size'],
];
const SIZE = '42_size-compressed'; // the size row of the short table
// The name of a value in the run file.
const metricOf = (key, group) => `${key === 'DEFAULT' ? group : key}.median`;

// The geometric mean; undefined when a value is missing.
const geomean = (v) => (v.length === 0 || v.some((x) => x === undefined) ? undefined : Math.exp(v.reduce((a, x) => a + Math.log(x), 0) / v.length));
// means(frameworks, ids, median) = { mean(fw), slowdown(fw) } of the benchmarks `ids`.
// The slowdown of a framework: its geometric mean over the geometric mean of the fastest median
// of each benchmark (the fastest of the frameworks of this table), as the jfb result table does.
const means = (frameworks, ids, median) => {
  const mean = (fw) => geomean(ids.map((id) => median(fw, id)));
  const best = geomean(ids.map((id) => Math.min(...frameworks.map((fw) => median(fw, id)).filter((x) => x !== undefined))));
  return { mean, slowdown: (fw) => (mean(fw) === undefined ? undefined : mean(fw) / best) };
};

const read = (f) => {
  try {
    return fs.readFileSync(f, 'utf8').trim();
  } catch {
    return '';
  }
};

// ---------------------------------------------------------------- the run file from the result files
const record = () => {
  const frameworks = rest.slice(rest.indexOf('--') + 1).map((f) => f.replace(/^keyed\//, ''));
  const dir = path.join(jfb, 'webdriver-ts', 'results');
  if (!fs.existsSync(dir)) fail(`no result files in ${dir}: run scripts/jfb.sh bench first`);
  const files = fs.readdirSync(dir).filter((f) => f.endsWith('.json'));
  const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  // results[framework][benchmark id] = the file's values; title[framework] = "name version"
  const results = {};
  const title = {};
  for (const fw of frameworks) {
    results[fw] = {};
    title[fw] = fw;
    const re = new RegExp(`^${esc(fw)}(?:-v([^_]*))?-keyed_(.+)\\.json$`);
    for (const f of files) {
      const m = re.exec(f);
      if (!m) continue;
      if (m[1]) title[fw] = `${fw} ${m[1]}`;
      results[fw][m[2]] = JSON.parse(fs.readFileSync(path.join(dir, f), 'utf8')).values;
    }
  }
  const rows = ROWS.filter(([id, , key]) => frameworks.some((fw) => results[fw][id]?.[key]?.median !== undefined));
  if (rows.length === 0) fail(`no result file of ${frameworks.join(', ')} in ${dir}`);
  const cpu = rows.filter((r) => r[4] === 'cpu');
  const { mean, slowdown } = means(frameworks, cpu.map((r) => r[0]), (fw, id) => results[fw][id]?.total?.median);
  const tsv = [];
  for (const [id, , , unit, group] of rows) {
    for (const fw of frameworks) {
      for (const [metric, v] of Object.entries(results[fw][id] ?? {})) tsv.push([`${fw}/${id}`, metricOf(metric, group), v.median, unit]);
    }
    if (group !== 'cpu' || id !== cpu[cpu.length - 1][0]) continue;
    for (const fw of frameworks) {
      if (mean(fw) === undefined) continue;
      tsv.push([`${fw}/cpu`, 'total.geomean', Number(mean(fw).toFixed(2)), 'ms']);
      tsv.push([`${fw}/cpu`, 'total.slowdown', Number(slowdown(fw).toFixed(3)), 'x']);
    }
  }

  const sh = (cmd, args) => execFileSync(cmd, args, { cwd: root, encoding: 'utf8' }).trim();
  const commit = read(path.join(dir, '.boink-commit')) || fail('no results/.boink-commit: the result files are not of scripts/jfb.sh bench');
  const head = sh('git', ['rev-parse', 'HEAD']);
  if (commit !== head) fail(`the result files are of commit ${commit.slice(0, 8)}, HEAD is ${head.slice(0, 8)}: run scripts/jfb.sh bench again`);
  const slots = read(path.join(dir, '.boink-slots')).split('\n').filter(Boolean);
  const allSlots = slots.length > 0 && slots.every((n) => n === '6');
  const browsers = [...new Set(read(path.join(dir, '.boink-browser')).split('\n').map((l) => l.trim()).filter(Boolean))];
  if (browsers.length !== 1) fail(`the runs used ${browsers.length} browsers (${browsers.join('; ')}): a table is of one browser; run scripts/jfb.sh bench again`);
  const date = new Date(Math.max(...files.map((f) => fs.statSync(path.join(dir, f)).mtimeMs))).toISOString().slice(0, 10);
  const cpuModel = os.cpus()[0].model.trim();
  const ram = `${Math.round(os.totalmem() / 2 ** 30)} GiB`;
  const governor = read('/sys/devices/system/cpu/cpu0/cpufreq/scaling_governor') || 'unknown';
  const boink = /^pub const version = "(.*)";/m.exec(read(path.join(root, 'zig/boink/src/gen.zig')))?.[1] ?? 'unknown';
  const osName = /^PRETTY_NAME="?([^"\n]*)"?$/m.exec(read('/etc/os-release'))?.[1] ?? os.type();
  // The files of the Boink entry (perf/jfb/boink-keyed/dist, built by scripts/jfb.sh build): raw
  // bytes, and Brotli quality 11 as perf/sizes.tsv measures runtime.js.
  const entryFile = (name) => {
    try {
      const b = fs.readFileSync(path.join(root, 'perf/jfb/boink-keyed/dist', name));
      const br = zlib.brotliCompressSync(b, { params: { [zlib.constants.BROTLI_PARAM_QUALITY]: 11, [zlib.constants.BROTLI_PARAM_SIZE_HINT]: b.length } }).length;
      return `${name} ${b.length.toLocaleString('en-US')} B (${br.toLocaleString('en-US')} B with Brotli)`;
    } catch {
      return `${name} not built`;
    }
  };
  const slotsText = allSlots
    ? 'each run held all 6 job slots of the machine (scripts/job.sh --slots heavy=4,medium=2)'
    : 'the runs did not hold all 6 job slots of the machine: other jobs could run beside them';
  // The wrapper of scripts/jfb.sh (need_chrome) makes each start headless and without the spare renderer.
  const header = [
    '# perf/runs: one js-framework-benchmark run, made by scripts/jfb.sh table (docs/BOINK_BENCHMARKS.md 3, 4, 6). Do not edit by hand',
    '# columns: case (framework/benchmark), metric, value, unit',
    `# commit: ${commit.slice(0, 8)}`,
    `# date: ${date}`,
    `# machine: ${cpuModel} (${os.arch()}), ${os.cpus().length} threads, ${ram}, ${osName}, kernel ${os.release()}, governor ${governor}; ${slotsText}`,
    `# browser: ${browsers[0]}, headless, feature SpareRendererForSitePerProcess disabled`,
    `# driver: js-framework-benchmark@${pin.slice(0, 7)}, puppeteer runner, 15 runs for each CPU benchmark (25 for 04_select1k), 1 for memory and sizes; warmup as the harness sets it`,
    `# flavor: boink: examples/jsbench_tpl, release, --opt=speed; runtime.js: the release one, comments stripped; ${entryFile('app.wasm')}, ${entryFile('runtime.js')}`,
    `# tools: roc ${read(path.join(root, '.roc-version'))}, zig ${sh('tools/zig/zig', ['version'])}, node ${process.version}, boink ${boink}`,
    `# frameworks: ${frameworks.map((fw) => title[fw]).join(', ')}`,
  ];
  const text = [...header, ...tsv.map((l) => l.join('\t'))].join('\n') + '\n';
  const out = path.join(root, 'perf', 'runs', `${date}-jfb-${commit.slice(0, 7)}.tsv`);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, text);
  console.error(`[jfb] ${path.relative(root, out)} written (${tsv.length} lines)`);
  return text;
};

// ---------------------------------------------------------------- the tables from the run file
const text = from ? read(path.resolve(from)) || fail(`no run file ${from}`) : record();
const name = from ?? 'the run file';
const header = {};
const values = {}; // values[case][metric]
for (const line of text.split('\n')) {
  const h = /^# ([a-z/]+): (.*)$/.exec(line);
  if (h) header[h[1]] = h[2];
  if (!line || line.startsWith('#')) continue;
  const [c, metric, value] = line.split('\t');
  if (value === undefined || !Number.isFinite(Number(value))) fail(`${name}: not a line of a run file: ${line}`);
  (values[c] ??= {})[metric] = Number(value);
}
// part(key, re) = the groups of a header line; a run file without it cannot give the tables.
const part = (key, re) => re.exec(header[key] ?? '') ?? fail(`${name}: no header line "# ${key}:" of the form ${re}`);
const runTitles = part('frameworks', /^\S.*$/)[0].split(', ');
// The label of boink in the full table is its version. A run of another boink version than the
// one of zig/boink/src/gen.zig (the run file's "# tools:" line) is labeled by its commit.
const runBoink = /, boink (\S+)$/.exec(header.tools ?? '')?.[1];
const nowBoink = /^pub const version = "(.*)";/m.exec(read(path.join(root, 'zig/boink/src/gen.zig')))?.[1];
const runCommit = /^\w+$/.exec(header.commit ?? '')?.[0].slice(0, 7);
const titles = runTitles.map((t) => (t.startsWith('boink ') && runBoink !== undefined && runBoink !== nowBoink && runCommit ? `boink (commit ${runCommit})` : t));
const frameworks = titles.map((t) => t.split(' ')[0]);
const median = (fw, id, key, group) => values[`${fw}/${id}`]?.[metricOf(key, group)];
const rows = ROWS.filter(([id, , key, , group]) => frameworks.some((fw) => median(fw, id, key, group) !== undefined));
if (rows.length === 0) fail(`${name}: no value of ${frameworks.join(', ')}`);

const fmt = (v, unit) => (v === undefined ? '-' : unit === 'MB' || unit === 'x' ? v.toFixed(2) : v.toFixed(1));
const of = (group) => rows.filter((r) => r[4] === group);
const stats = (group) => means(frameworks, of(group).map((r) => r[0]), (fw, id) => median(fw, id, of(group)[0][2], group));
const cpu = stats('cpu');
const memory = stats('memory');
// The means of the run file are the means of its medians.
for (const fw of frameworks) {
  for (const [metric, v, digits] of [['total.geomean', cpu.mean(fw), 2], ['total.slowdown', cpu.slowdown(fw), 3]]) {
    const file = values[`${fw}/cpu`]?.[metric];
    if (file !== undefined && file !== Number(v?.toFixed(digits))) fail(`${name}: ${fw}/cpu ${metric} is ${file}, but the medians of the file give ${v?.toFixed(digits)}`);
  }
}

// The full table: full[i] = { kind: item|mean|slowdown, group, id, unit, label, cells }.
const full = [];
const push = (kind, group, id, unit, label, value) => full.push({ kind, group, id, unit, label, cells: frameworks.map((fw) => fmt(value(fw), unit)) });
for (const [id, label, key, unit, group] of rows) {
  push('item', group, id, unit, `${label} (${unit})`, (fw) => median(fw, id, key, group));
  if (id !== of(group)[of(group).length - 1][0]) continue;
  if (group === 'cpu') {
    push('mean', group, '', 'ms', `Geometric mean of the ${of(group).length} times above (ms)`, cpu.mean);
    push('slowdown', group, '', 'x', 'Slowdown: that mean against the mean of the fastest time of each benchmark', cpu.slowdown);
  }
  if (group === 'memory') push('mean', group, '', 'MB', `Geometric mean of the ${of(group).length} memory results above (MB)`, memory.mean);
}

// The agreement check: each mean and slowdown that the tables print must agree with the item
// rows as the full table prints them. The recomputation does not use geomean() above: it is the
// n-th root of the product of the printed numbers. A printed number is at most half a unit of
// its last digit from its value (h), and that gives the tolerance.
const root_ = (v) => Math.pow(v.reduce((a, x) => a * x, 1), 1 / v.length);
const slack = (v, h) => v.reduce((a, x) => a - Math.log(1 - h / x), 0) / v.length; // of ln(mean)
const half = (unit) => (unit === 'MB' || unit === 'x' ? 0.005 : 0.05);
for (const row of full.filter((r) => r.kind !== 'item')) {
  const items = full.filter((r) => r.kind === 'item' && r.group === row.group);
  const h = half(items[0].unit);
  frameworks.forEach((fw, i) => {
    if (row.cells[i] === '-') return;
    const v = items.map((r) => Number(r.cells[i]));
    let want = root_(v);
    let tol = slack(v, h);
    if (row.kind === 'slowdown') {
      const best = items.map((r) => Math.min(...r.cells.filter((c) => c !== '-').map(Number)));
      want /= root_(best);
      tol += slack(best, h);
    }
    const max = want * (Math.exp(tol) - 1) + half(row.unit);
    if (!(Math.abs(Number(row.cells[i]) - want) <= max)) {
      fail(`the tables do not agree: "${row.label}" of ${fw} is ${row.cells[i]}, but the ${items.length} rows of the full table give ${want.toFixed(3)} (tolerance ${max.toFixed(3)})`);
    }
  });
}

const line = (label, cells) => `| ${label} | ${cells.join(' | ')} |`;
const align = `|---|${frameworks.map(() => '---:').join('|')}|`;
const fullTable = [line('Benchmark', titles), align, ...full.map((r) => line(r.label, r.cells))];

// The short table: its cells are the cells of the full table.
const row = (kind, group, id = '') => full.find((r) => r.kind === kind && r.group === group && r.id === id);
const short = [
  [row('mean', 'cpu'), `CPU: the geometric mean of the ${of('cpu').length} times (ms)`],
  [row('slowdown', 'cpu'), 'CPU: the slowdown, that mean against the mean of the fastest time of each benchmark'],
  [row('mean', 'memory'), `Memory: the geometric mean of the ${of('memory').length} results (MB)`],
  [row('item', 'size', SIZE), 'Size: the compressed page (kB)'],
].filter(([r]) => r);
const shortTable = [line('Result', frameworks), align, ...short.map(([r, label]) => line(label, r.cells))];

// ---------------------------------------------------------------- conditions
const commit = part('commit', /^\w+$/)[0];
const date = part('date', /^[\d-]+$/)[0];
const machine = part('machine', /^((.*?), .*), kernel (\S+), (governor \S+); (.*)$/);
const browser = part('browser', /^(.*?), .*$/);
const conditions = [
  ['Date', date],
  ['Commit', commit],
  ['Machine', `${machine[1]}, Linux ${machine[3]}, ${machine[4]}`],
  ['Browser', browser[0]],
  ['Harness', `krausest/js-framework-benchmark at ${part('driver', /^js-framework-benchmark@(\w+), /)[1]}, its Puppeteer runner, 15 runs for each time (25 for the row selection), the median`],
  ['Boink entry', `examples/jsbench_tpl, release build, --opt=speed, roc ${part('tools', /^roc (\S+), /)[1]}`],
  ['Boink files', part('flavor', /; (app\.wasm .*)$/)[1]],
  ['Load', `one session; ${machine[5]}`],
];
const lead = `The run of ${date} at commit ${commit}:`;
const fullBlock = [lead, '', ...fullTable, '', '| Condition | Value |', '|---|---|', ...conditions.map(([k, v]) => `| ${k} | ${v} |`)].join('\n');
const shortBlock = [...shortTable, '', `Conditions: the run of ${date} at commit ${commit}, on one machine (${machine[2]}), in ${browser[1]} (headless), in one session.`].join('\n');
console.log(`${shortBlock}\n\n${fullBlock}`);

if (readme || check) {
  for (const [rel, mark, block] of [['docs/DEVELOPING.md', 'jfb-table', shortBlock], ['perf/jfb/README.md', 'jfb-full-table', fullBlock]]) {
    const file = path.join(root, rel);
    const old = fs.readFileSync(file, 'utf8');
    const re = new RegExp(`(<!-- ${mark}:begin -->\\n)[\\s\\S]*?(<!-- ${mark}:end -->)`);
    if (!re.test(old)) fail(`${rel} has no ${mark} marks`);
    const next = old.replace(re, (_, a, b) => `${a}${block}\n${b}`);
    if (check && next !== old) fail(`${rel}: the table between the ${mark} marks is not the table of ${name}: run scripts/jfb.sh table --readme${from ? ` --from ${from}` : ''}`);
    if (!check) fs.writeFileSync(file, next);
    console.error(`[jfb] ${rel}: the table between the ${mark} marks ${check ? 'is the table of the run' : 'written'}`);
  }
}
