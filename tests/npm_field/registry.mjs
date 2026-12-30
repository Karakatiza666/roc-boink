// A registry of npm with a few made-up packages, for scripts/npm-field.sh.
// Usage: node registry.mjs <port> <work dir> [<a node_modules with esbuild>]
//
// | Package        | What it is for                                                                      |
// |----------------|-------------------------------------------------------------------------------------|
// | tiny           | 1.0.0 and 1.1.0 are old, 2.0.0 is one hour old. It needs `dep`                       |
// | dep            | its install script writes the file `script-ran` into the work directory              |
// | @acme/private  | needs the login of the home directory, `secret`                                     |
// | esbuild        | the real one, for a component file that imports                                     |
//
// <work dir>/requests.txt gets one line for each archive. While <work dir>/changed exists, each archive has other
// bytes, and the hashes that the registry gives fit them.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { appendFileSync, cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, utimesSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { join, resolve } from 'node:path';
import { gzipSync } from 'node:zlib';

const [port, work, modules] = [process.argv[2], resolve(process.argv[3]), process.argv[4]];
const url = `http://localhost:${port}`;
const day = 24 * 3600 * 1000;
const packages = {};

// `make(dir)` writes the files of the package.
function add(manifest, age, make) {
	const { name, version } = manifest;
	const archives = ['', 'changed'].map((extra) => {
		const top = join(work, 'archives', `${name.replace('/', '-')}-${version}${extra}`);
		rmSync(top, { recursive: true, force: true });
		mkdirSync(join(top, 'package'), { recursive: true });
		make(join(top, 'package'));
		writeFileSync(join(top, 'package/package.json'), JSON.stringify({ license: 'MIT', ...manifest }));
		if (extra) writeFileSync(join(top, 'package/extra.js'), 'evil');
		// Each start gives the same bytes, so that a lock file fits after it.
		// `ustar` has no time of access, and the names have `/` also on Windows.
		const files = readdirSync(join(top, 'package'), { recursive: true }).map((x) => `package/${x.replaceAll('\\', '/')}`).sort();
		for (const f of files) utimesSync(join(top, f), 1, 1);
		execFileSync('tar', ['--format=ustar', '-cf', 'a.tar', ...files.filter((f) => statSync(join(top, f)).isFile())], { cwd: top, env: { ...process.env, COPYFILE_DISABLE: '1' } });
		return gzipSync(readFileSync(join(top, 'a.tar')));
	});
	(packages[name] ??= {})[version] = { manifest, archives, time: new Date(Date.now() - age).toISOString() };
}

for (const [version, age] of [['1.0.0', 90 * day], ['1.1.0', 30 * day], ['2.0.0', day / 24]])
	add({ name: 'tiny', version, main: 'index.js', dependencies: { dep: '^1.0.0' } }, age, (dir) => {
		writeFileSync(join(dir, 'index.js'), `module.exports = 'tiny ${version} with ' + require('dep');\n`);
		writeFileSync(join(dir, 'sun.svg'), `<svg xmlns="http://www.w3.org/2000/svg"><!-- ${version} --></svg>\n`);
	});
const script = `node -e "require('fs').writeFileSync(${JSON.stringify(join(work, 'script-ran')).replaceAll('"', "'")}, '')"`;
add({ name: 'dep', version: '1.0.0', main: 'index.js', scripts: { preinstall: script, install: script, postinstall: script } }, 90 * day, (dir) =>
	writeFileSync(join(dir, 'index.js'), "module.exports = 'dep';\n"));
add({ name: '@acme/private', version: '1.0.0' }, 90 * day, () => {});
if (modules)
	for (const name of ['esbuild', ...readdirSync(join(modules, '@esbuild')).map((x) => `@esbuild/${x}`)]) {
		const manifest = JSON.parse(readFileSync(join(modules, name, 'package.json'), 'utf8'));
		// Only the program of this system is here.
		if (manifest.optionalDependencies) manifest.optionalDependencies = Object.fromEntries(Object.entries(manifest.optionalDependencies).filter(([x]) => existsSync(join(modules, x))));
		add(manifest, 90 * day, (dir) => cpSync(join(modules, name), dir, { recursive: true }));
	}

createServer((req, res) => {
	const path = decodeURIComponent(new URL(req.url, url).pathname).slice(1);
	const which = existsSync(join(work, 'changed')) ? 1 : 0;
	const send = (code, type, body) => res.writeHead(code, { 'content-type': type }).end(body);
	const [, name, version] = path.match(/^(.*)\/-\/(.*)\.tgz$/) ?? [, path];
	const found = packages[name];
	if (!found || (version && !found[version])) return send(404, 'application/json', '{"error":"not found"}');
	if (name === '@acme/private' && req.headers.authorization !== 'Bearer secret') return send(401, 'application/json', '{"error":"login needed"}');
	if (version) {
		appendFileSync(join(work, 'requests.txt'), `${name} ${version}\n`);
		return send(200, 'application/octet-stream', found[version].archives[which]);
	}
	const versions = {}, time = {};
	for (const [v, p] of Object.entries(found)) {
		time[v] = p.time;
		versions[v] = {
			...p.manifest,
			hasInstallScript: !!p.manifest.scripts?.postinstall,
			dist: {
				tarball: `${url}/${name}/-/${v}.tgz`,
				integrity: 'sha512-' + createHash('sha512').update(p.archives[which]).digest('base64'),
				shasum: createHash('sha1').update(p.archives[which]).digest('hex'),
			},
		};
	}
	time.created = time.modified = Object.values(time).sort()[0];
	send(200, 'application/json', JSON.stringify({ name, 'dist-tags': { latest: Object.keys(versions).at(-1) }, versions, time }));
}).listen(port, 'localhost', () => console.log('ready'));
