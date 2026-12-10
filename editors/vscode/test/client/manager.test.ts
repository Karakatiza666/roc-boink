// The binary manager against a local HTTP server that serves fake GitHub releases.
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as http from "node:http";
import * as path from "node:path";
import { createHash } from "node:crypto";
import { AddressInfo } from "node:net";
import { BoinkError, BoinkManager } from "../../src/boink-binary";
import { targzOf } from "./helpers";

const ROOT = path.resolve(__dirname, "../../.tmp");
const blobs = new Map<string, Buffer>();
const repos = new Map<string, unknown[]>();
let base = "";
let requests = 0;
let server: http.Server;

/** The bin/boink of an archive (text, so the tests can read it). */
const binOf = (version: string) => `#!/bin/sh\necho boink ${version}\n`;

function archive(version: string, bin: string | Buffer = binOf(version)): Buffer {
  return targzOf([
    { name: "bin/", type: "5" },
    { name: "bin/boink", data: bin, mode: 0o644 },
    { name: "LICENSE", data: "UPL" },
  ]);
}

/** A release; `tools` adds the x86_64-linux tool row, `badSha` spoils its sha256. */
/** Bytes like a signed Mach-O's: the magic, every byte value, and an LC_CODE_SIGNATURE-like tail. */
const MACHO = Buffer.concat([Buffer.from([0xcf, 0xfa, 0xed, 0xfe]), Buffer.from(Array.from({ length: 256 }, (_, i) => i)), Buffer.alloc(700, 0x1d)]);

/** A release; `tools` adds the x86_64-linux tool row, `badSha` spoils its sha256, `file` renames the archive, `bin` is its bin/boink. */
function release(repo: string, tag: string, o: { tools?: boolean; draft?: boolean; badSha?: boolean; file?: string; bin?: Buffer } = {}): void {
  const files: unknown[] = [{ name: "web", kind: "platform", url: `${base}/x`, sha256: "00", bytes: 1 }];
  if (o.tools) {
    const data = archive(tag, o.bin);
    const file = o.file ?? `boink-${tag}-x86_64-linux.tar.gz`;
    blobs.set(`/blob/${repo}/${file}`, data);
    files.push({
      name: "boink-x86_64-linux", kind: "tool", target: "x86_64-linux", file,
      url: `${base}/dl/${repo}/${file}`, // redirects to /blob/...
      sha256: o.badSha ? "0".repeat(64) : createHash("sha256").update(data).digest("hex"), bytes: data.length,
    });
  }
  blobs.set(`/dl/${repo}/${tag}/manifest.json`, Buffer.from(JSON.stringify({ version: tag, files })));
  const list = repos.get(repo) ?? [];
  list.unshift({
    tag_name: tag, draft: !!o.draft, prerelease: false,
    assets: [{ name: "manifest.json", browser_download_url: `${base}/dl/${repo}/${tag}/manifest.json` }],
  });
  repos.set(repo, list);
}

before(async () => {
  server = http.createServer((req, res) => {
    requests++;
    const url = req.url ?? "";
    const m = /^\/repos\/(.+)\/releases/.exec(url);
    if (m && m[1] === "rl/x") {
      res.writeHead(403, { "x-ratelimit-remaining": "0", "x-ratelimit-reset": "1700000000" }).end("{}");
    } else if (m && repos.has(m[1])) {
      res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(repos.get(m[1])));
    } else if (url.startsWith("/dl/") && url.endsWith(".tar.gz")) {
      res.writeHead(302, { location: url.replace("/dl/", "/blob/") }).end();
    } else if (blobs.has(url)) {
      res.writeHead(200).end(blobs.get(url));
    } else {
      res.writeHead(404).end();
    }
  });
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  release("o/new", "0.0.1");
  release("o/new", "0.0.2", { tools: true });
  release("o/new", "0.0.3", { tools: true, draft: true });
  release("o/old", "0.0.1");
  release("o/bad", "0.0.2", { tools: true, badSha: true });
  release("o/upd", "0.0.2", { tools: true });
  release("o/name", "0.0.2", { tools: true, file: "boink-x86_64-linux.tar.gz" });
  release("o/macho", "0.0.2", { tools: true, bin: MACHO });
  fs.mkdirSync(ROOT, { recursive: true });
});

after(() => server.close());

function manager(repo: string, extra: Partial<ConstructorParameters<typeof BoinkManager>[0]> = {}) {
  const storageDir = fs.mkdtempSync(path.join(ROOT, "mgr-"));
  return new BoinkManager({ storageDir, repo, apiBase: base, platform: "linux", arch: "x64", apiTimeoutMs: 5000, downloadTimeoutMs: 5000, ...extra });
}

const kindOf = async (p: Promise<unknown>) => {
  try {
    await p;
  } catch (e) {
    assert.ok(e instanceof BoinkError, String(e));
    return { kind: e.kind, message: e.message };
  }
  assert.fail("no error");
};

test("latest: downloads the newest release with a tool row, then uses the cache offline", async () => {
  const m = manager("o/new");
  const steps: string[] = [];
  const r = await m.ensure("latest", (msg) => steps.push(msg));
  assert.equal(r.version, "0.0.2");
  assert.equal(r.source, "download");
  assert.equal(r.path, path.join(m.root, "0.0.2", "bin", "boink"));
  assert.equal(fs.readFileSync(r.path, "utf8"), "#!/bin/sh\necho boink 0.0.2\n");
  assert.equal(fs.statSync(r.path).mode & 0o777, 0o755);
  assert.ok(steps.some((s) => s.startsWith("downloading")));
  assert.deepEqual(fs.readdirSync(m.root), ["0.0.2"]);
  const before = requests;
  const again = await m.ensure("latest");
  assert.equal(again.source, "cache");
  assert.equal(requests, before);
});

test("pinned: a cached version needs no network; another one is downloaded", async () => {
  const m = manager("o/new");
  await m.ensure("0.0.2");
  const before = requests;
  assert.equal((await m.ensure("v0.0.2")).source, "cache");
  assert.equal(requests, before);
  const e = await kindOf(m.ensure("0.0.1"));
  assert.equal(e.kind, "no-release");
  assert.match(e.message, /0\.0\.1 .*no boink archive for x86_64-linux/);
  assert.equal((await kindOf(m.ensure("9.9.9"))).kind, "no-release");
});

test("only releases without tool rows (0.0.1): a readable error", async () => {
  const e = await kindOf(manager("o/old").ensure("latest"));
  assert.equal(e.kind, "no-release");
  assert.match(e.message, /boink\.path/);
});

test("a sha256 mismatch installs nothing", async () => {
  const m = manager("o/bad");
  const e = await kindOf(m.ensure("latest"));
  assert.equal(e.kind, "verify");
  assert.deepEqual(m.installedVersions(), []);
  assert.ok(!fs.existsSync(m.root) || fs.readdirSync(m.root).length === 0);
});

test("update check, install and prune keep the current and the previous version", async () => {
  const m = manager("o/upd");
  fs.mkdirSync(path.join(m.root, "0.0.0", "bin"), { recursive: true });
  fs.writeFileSync(m.binaryPath("0.0.0"), "old");
  await m.install(await m.resolve("latest"));
  assert.equal(await m.checkForUpdate(), undefined);
  release("o/upd", "0.0.4", { tools: true });
  const u = await m.checkForUpdate();
  assert.equal(u?.version, "0.0.4");
  await m.install(u!);
  m.prune("0.0.4");
  assert.deepEqual(m.installedVersions(), ["0.0.4", "0.0.2"]);
});

test("rate limit, offline, unsupported platform", async () => {
  const rl = await kindOf(manager("rl/x").ensure("latest"));
  assert.equal(rl.kind, "rate-limit");
  assert.match(rl.message, /rate limit/);
  const off = await kindOf(manager("o/new", { apiBase: "http://127.0.0.1:9" }).ensure("latest"));
  assert.equal(off.kind, "offline");
  const un = await kindOf(manager("o/new", { platform: "darwin", arch: "x64" }).ensure("latest"));
  assert.equal(un.kind, "unsupported");
  assert.match(un.message, /boink\.path/);
});

after(() => {
  for (const d of fs.readdirSync(ROOT)) if (d.startsWith("mgr-")) fs.rmSync(path.join(ROOT, d), { recursive: true, force: true });
});

test("a tool row whose archive is not boink-VERSION-TARGET.tar.gz is not used", async () => {
  const m = manager("o/name");
  const e = await kindOf(m.ensure("0.0.2"));
  assert.equal(e.kind, "no-release");
  assert.deepEqual(m.installedVersions(), []);
});

test("a missing target: the release has no archive for this machine", async () => {
  const e = await kindOf(manager("o/new", { arch: "arm64" }).ensure("0.0.2"));
  assert.equal(e.kind, "no-release");
  assert.match(e.message, /no boink archive for aarch64-linux/);
});

test("the installed binary is byte-identical to the archive member (an ad-hoc signature stays intact)", async () => {
  const m = manager("o/macho");
  const r = await m.ensure("0.0.2");
  assert.ok(fs.readFileSync(r.path).equals(MACHO));
  assert.equal(fs.statSync(r.path).mode & 0o777, 0o755);
});
