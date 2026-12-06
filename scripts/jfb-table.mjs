// The table of a js-framework-benchmark run (scripts/jfb.sh table): reads the harness's result
// files, prints the Markdown table, writes perf/runs/<date>-jfb-<commit7>.tsv with the
// conditions (docs/BOINK_BENCHMARKS.md 3 and 4), and with --readme puts the table into
// README.md between the `jfb-table` marks (the two marks alone, with no run recorded yet).
//
//   node scripts/jfb-table.mjs JFB_DIR PIN [--readme] -- NAME...   (a name of frameworks/keyed/)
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
const readme = rest.includes('--readme');
const frameworks = rest.slice(rest.indexOf('--') + 1).map((f) => f.replace(/^keyed\//, ''));
const dir = path.join(jfb, 'webdriver-ts', 'results');
const fail = (m) => {
  console.error(`jfb-table: ${m}`);
  process.exit(1);
};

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
const median = (fw, id, key) => results[fw][id]?.[key]?.median;
const rows = ROWS.filter(([id, , key]) => frameworks.some((fw) => median(fw, id, key) !== undefined));
if (rows.length === 0) fail(`no result file of ${frameworks.join(', ')} in ${dir}`);

const fmt = (v, unit) => (v === undefined ? '-' : unit === 'MB' ? v.toFixed(2) : v.toFixed(1));
const cpu = rows.filter((r) => r[4] === 'cpu');
// The geometric mean of the CPU medians, only for a framework that has all of them.
const geomean = (fw) => {
  const v = cpu.map(([id, , key]) => median(fw, id, key));
  if (v.length === 0 || v.some((x) => x === undefined)) return undefined;
  return Math.exp(v.reduce((a, x) => a + Math.log(x), 0) / v.length);
};

// The slowdown of a framework: its geometric mean over the geometric mean of the fastest median
// of each benchmark (the fastest of the frameworks of this table), as the jfb result table does.
const best = cpu.map(([id, , key]) => Math.min(...frameworks.map((fw) => median(fw, id, key)).filter((x) => x !== undefined)));
const bestMean = cpu.length === 0 ? undefined : Math.exp(best.reduce((a, x) => a + Math.log(x), 0) / best.length);
const slowdown = (fw) => (geomean(fw) === undefined ? undefined : geomean(fw) / bestMean);

const lines = [];
lines.push(`| Benchmark | ${frameworks.map((fw) => title[fw]).join(' | ')} |`);
lines.push(`|---|${frameworks.map(() => '---:').join('|')}|`);
const tsv = [];
for (const [id, label, key, unit, group] of rows) {
  lines.push(`| ${label} (${unit}) | ${frameworks.map((fw) => fmt(median(fw, id, key), unit)).join(' | ')} |`);
  for (const fw of frameworks) {
    const values = results[fw][id];
    if (!values) continue;
    for (const [metric, v] of Object.entries(values)) tsv.push([`${fw}/${id}`, `${metric === 'DEFAULT' ? group : metric}.median`, v.median, unit]);
  }
  if (group === 'cpu' && id === cpu[cpu.length - 1][0]) {
    lines.push(`| Geometric mean of the ${cpu.length} times above (ms) | ${frameworks.map((fw) => fmt(geomean(fw), 'ms')).join(' | ')} |`);
    lines.push(`| Slowdown: that mean against the mean of the fastest time of each benchmark | ${frameworks.map((fw) => (slowdown(fw) === undefined ? '-' : slowdown(fw).toFixed(2))).join(' | ')} |`);
    for (const fw of frameworks) {
      if (geomean(fw) === undefined) continue;
      tsv.push([`${fw}/cpu`, 'total.geomean', Number(geomean(fw).toFixed(2)), 'ms']);
      tsv.push([`${fw}/cpu`, 'total.slowdown', Number(slowdown(fw).toFixed(3)), 'x']);
    }
  }
}

// ---------------------------------------------------------------- conditions
const read = (f) => {
  try {
    return fs.readFileSync(f, 'utf8').trim();
  } catch {
    return '';
  }
};
const sh = (cmd, args) => execFileSync(cmd, args, { cwd: root, encoding: 'utf8' }).trim();
const commit = read(path.join(dir, '.boink-commit')) || fail('no results/.boink-commit: the result files are not of scripts/jfb.sh bench');
const head = sh('git', ['rev-parse', 'HEAD']);
if (commit !== head) fail(`the result files are of commit ${commit.slice(0, 8)}, HEAD is ${head.slice(0, 8)}: run scripts/jfb.sh bench again`);
const slots = read(path.join(dir, '.boink-slots')).split('\n').filter(Boolean);
const allSlots = slots.length > 0 && slots.every((n) => n === '6');
const browsers = [...new Set(read(path.join(dir, '.boink-browser')).split('\n').map((l) => l.trim()).filter(Boolean))];
if (browsers.length !== 1) fail(`the runs used ${browsers.length} browsers (${browsers.join('; ')}): a table is of one browser; run scripts/jfb.sh bench again`);
const browser = browsers[0];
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
const entryFiles = `${entryFile('app.wasm')}, ${entryFile('runtime.js')}`;
const slotsText = allSlots
  ? 'each run held all 6 job slots of the machine (scripts/job.sh --slots heavy=4,medium=2)'
  : 'the runs did not hold all 6 job slots of the machine: other jobs could run beside them';

const conditions = [
  ['Date', date],
  ['Commit', commit.slice(0, 8)],
  ['Machine', `${cpuModel} (${os.arch()}), ${os.cpus().length} threads, ${ram}, ${osName}, Linux ${os.release()}, governor ${governor}`],
  // The wrapper of scripts/jfb.sh (need_chrome) makes each start headless and without the spare renderer.
  ['Browser', `${browser}, headless, feature SpareRendererForSitePerProcess disabled`],
  ['Harness', `krausest/js-framework-benchmark at ${pin.slice(0, 7)}, its Puppeteer runner, 15 runs for each time (25 for the row selection), the median`],
  ['Boink entry', `examples/jsbench_tpl, release build, --opt=speed, roc ${read(path.join(root, '.roc-version'))}`],
  ['Boink files', entryFiles],
  ['Load', `one session; ${slotsText}`],
];
const lead = `The run of ${date} at commit ${commit.slice(0, 8)}:`;
const block = [lead, '', ...lines, '', '| Condition | Value |', '|---|---|', ...conditions.map(([k, v]) => `| ${k} | ${v} |`)].join('\n');
console.log(block);

const out = path.join(root, 'perf', 'runs', `${date}-jfb-${commit.slice(0, 7)}.tsv`);
fs.mkdirSync(path.dirname(out), { recursive: true });
const header = [
  '# perf/runs: one js-framework-benchmark run, made by scripts/jfb.sh table (docs/BOINK_BENCHMARKS.md 3, 4, 6). Do not edit by hand',
  '# columns: case (framework/benchmark), metric, value, unit',
  `# commit: ${commit.slice(0, 8)}`,
  `# date: ${date}`,
  `# machine: ${cpuModel} (${os.arch()}), ${os.cpus().length} threads, ${ram}, ${osName}, kernel ${os.release()}, governor ${governor}; ${slotsText}`,
  `# browser: ${browser}, headless, feature SpareRendererForSitePerProcess disabled`,
  `# driver: js-framework-benchmark@${pin.slice(0, 7)}, puppeteer runner, 15 runs for each CPU benchmark (25 for 04_select1k), 1 for memory and sizes; warmup as the harness sets it`,
  `# flavor: boink: examples/jsbench_tpl, release-ops, --opt=speed; runtime.js: the release one, comments stripped; ${entryFiles}`,
  `# tools: roc ${read(path.join(root, '.roc-version'))}, zig ${sh('tools/zig/zig', ['version'])}, node ${process.version}, boink ${boink}`,
];
fs.writeFileSync(out, [...header, ...tsv.map((l) => l.join('\t'))].join('\n') + '\n');
console.error(`[jfb] ${path.relative(root, out)} written (${tsv.length} lines)`);

if (readme) {
  const file = path.join(root, 'README.md');
  const text = fs.readFileSync(file, 'utf8');
  const re = /(<!-- jfb-table:begin -->\n)[\s\S]*?(<!-- jfb-table:end -->)/;
  if (!re.test(text)) fail('README.md has no jfb-table marks');
  fs.writeFileSync(file, text.replace(re, (_, a, b) => `${a}${block}\n${b}`));
  console.error('[jfb] README.md: the table between the jfb-table marks written');
}
