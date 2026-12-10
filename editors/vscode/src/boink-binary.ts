// The managed boink binary: finds a release of boink for this machine on GitHub, downloads,
// checks and installs it under the extension's global storage. No VS Code API here, so that
// the tests can run it against a local HTTP server.
import * as fs from "node:fs";
import * as path from "node:path";
import { randomBytes } from "node:crypto";
import { extractFile } from "./tar";
import {
  GhRelease, Target, ToolRow, archiveName, candidates, compareVersions, exeName, manifestAsset, targetFor, toolRow, verify,
} from "./release";

export type BoinkErrorKind = "unsupported" | "offline" | "rate-limit" | "no-release" | "verify" | "http";

export class BoinkError extends Error {
  constructor(public readonly kind: BoinkErrorKind, message: string) {
    super(message);
  }
}

export interface ManagerOptions {
  /** The extension's global storage directory; versions go to `<storageDir>/boink/<version>/`. */
  storageDir: string;
  /** owner/name of the GitHub repository with the releases. */
  repo: string;
  /** The GitHub API base URL (injectable for tests). */
  apiBase?: string;
  platform?: string;
  arch?: string;
  log?: (msg: string) => void;
  /** Time limit of one API request, ms. */
  apiTimeoutMs?: number;
  /** Time limit of one archive download, ms. */
  downloadTimeoutMs?: number;
}

export interface Resolved {
  version: string;
  row: ToolRow;
}

export interface Installed {
  version: string;
  path: string;
  source: "cache" | "download";
}

export type Progress = (message: string, fraction?: number) => void;

export class BoinkManager {
  readonly root: string;
  readonly target: Target | undefined;
  private readonly platform: string;
  private readonly apiBase: string;
  private readonly log: (msg: string) => void;

  constructor(private readonly o: ManagerOptions) {
    this.root = path.join(o.storageDir, "boink");
    this.platform = o.platform ?? process.platform;
    this.target = targetFor(this.platform, o.arch ?? process.arch);
    this.apiBase = (o.apiBase ?? "https://api.github.com").replace(/\/$/, "");
    this.log = o.log ?? (() => {});
  }

  binaryPath(version: string): string {
    return path.join(this.root, version, "bin", exeName(this.platform));
  }

  /** The versions installed, newest first. */
  installedVersions(): string[] {
    let names: string[] = [];
    try {
      names = fs.readdirSync(this.root);
    } catch {
      return [];
    }
    return names
      .filter((n) => !n.startsWith(".") && fs.existsSync(this.binaryPath(n)))
      .sort((a, b) => compareVersions(b, a));
  }

  private requireTarget(): Target {
    if (!this.target) {
      throw new BoinkError(
        "unsupported",
        `boink releases have no build for ${this.platform}/${this.o.arch ?? process.arch}; build boink yourself and set "boink.path"`,
      );
    }
    return this.target;
  }

  private async get(url: string, timeoutMs: number, accept?: string): Promise<Response> {
    let res: Response;
    try {
      res = await fetch(url, {
        headers: { "User-Agent": "boink-vscode", ...(accept ? { Accept: accept } : {}) },
        redirect: "follow",
        signal: AbortSignal.timeout(timeoutMs),
      });
    } catch (e) {
      const cause = (e as { cause?: { message?: string } }).cause?.message;
      throw new BoinkError("offline", `cannot reach ${new URL(url).host}: ${cause ?? (e as Error).message}`);
    }
    if ((res.status === 403 || res.status === 429) && res.headers.get("x-ratelimit-remaining") === "0") {
      const reset = Number(res.headers.get("x-ratelimit-reset"));
      const when = reset ? ` (it resets at ${new Date(reset * 1000).toLocaleTimeString()})` : "";
      throw new BoinkError("rate-limit", `the GitHub API rate limit is reached${when}; try again later or set "boink.path"`);
    }
    if (!res.ok) throw new BoinkError("http", `GET ${url}: HTTP ${res.status} ${res.statusText}`);
    return res;
  }

  private async getJson(url: string): Promise<unknown> {
    const res = await this.get(url, this.o.apiTimeoutMs ?? 20000, "application/vnd.github+json");
    try {
      return await res.json();
    } catch {
      throw new BoinkError("http", `GET ${url}: the answer is not JSON`);
    }
  }

  /** The release for `want` ("latest" or a tag) that has a boink archive for this machine. */
  async resolve(want: string): Promise<Resolved> {
    const target = this.requireTarget();
    const releases = (await this.getJson(`${this.apiBase}/repos/${this.o.repo}/releases?per_page=30`)) as GhRelease[];
    if (!Array.isArray(releases)) throw new BoinkError("http", "the GitHub releases answer is not a list");
    const cands = candidates(releases, want);
    if (want !== "latest" && cands.length === 0) {
      throw new BoinkError("no-release", `${this.o.repo} has no release "${want}"`);
    }
    for (const r of cands) {
      const asset = manifestAsset(r);
      if (!asset) {
        this.log(`release ${r.tag_name}: no manifest.json, skipped`);
        continue;
      }
      const row = toolRow(await this.getJson(asset.browser_download_url), target);
      if (row && (row.file !== archiveName(r.tag_name, target) || !row.url.endsWith(`/${row.file}`))) {
        this.log(`release ${r.tag_name}: the tool row names ${row.file}, not ${archiveName(r.tag_name, target)}, skipped`);
        continue;
      }
      if (row) return { version: r.tag_name, row };
      this.log(`release ${r.tag_name}: no boink archive for ${target}, skipped`);
    }
    throw new BoinkError(
      "no-release",
      want === "latest"
        ? `no release of ${this.o.repo} has a boink archive for ${target} yet; set "boink.path" to a boink you built`
        : `release ${want} of ${this.o.repo} has no boink archive for ${target}`,
    );
  }

  /** Downloads, checks and installs `r`; returns the path of its binary. */
  async install(r: Resolved, progress: Progress = () => {}): Promise<string> {
    const final = path.join(this.root, r.version);
    if (fs.existsSync(this.binaryPath(r.version))) return this.binaryPath(r.version);
    progress(`downloading boink ${r.version}`, 0);
    this.log(`downloading ${r.row.url}`);
    const res = await this.get(r.row.url, this.o.downloadTimeoutMs ?? 300000);
    const chunks: Buffer[] = [];
    let got = 0;
    if (res.body) {
      for await (const c of res.body as unknown as AsyncIterable<Uint8Array>) {
        chunks.push(Buffer.from(c));
        got += c.length;
        if (got > r.row.bytes) break;
        progress(`downloading boink ${r.version}`, Math.min(got / r.row.bytes, 1));
      }
    }
    const data = Buffer.concat(chunks);
    try {
      verify(data, r.row);
    } catch (e) {
      throw new BoinkError("verify", (e as Error).message);
    }
    progress(`installing boink ${r.version}`);
    const bin = extractFile(data, `bin/${exeName(this.platform)}`);
    fs.mkdirSync(this.root, { recursive: true });
    const tmp = path.join(this.root, `.tmp-${randomBytes(6).toString("hex")}`);
    try {
      fs.mkdirSync(path.join(tmp, "bin"), { recursive: true });
      const tmpBin = path.join(tmp, "bin", exeName(this.platform));
      fs.writeFileSync(tmpBin, bin, { mode: 0o755 });
      fs.chmodSync(tmpBin, 0o755);
      fs.rmSync(final, { recursive: true, force: true });
      fs.renameSync(tmp, final);
    } finally {
      fs.rmSync(tmp, { recursive: true, force: true });
    }
    this.log(`installed boink ${r.version} at ${final}`);
    return this.binaryPath(r.version);
  }

  /**
   * A boink for `want`. A pinned version that is installed, or any installed version for
   * "latest", is used without the network; otherwise the release is downloaded.
   */
  async ensure(want: string, progress?: Progress): Promise<Installed> {
    this.requireTarget();
    const have = this.installedVersions();
    const norm = (t: string) => t.replace(/^v/, "");
    const cached = want === "latest" ? have[0] : have.find((v) => norm(v) === norm(want));
    if (cached) return { version: cached, path: this.binaryPath(cached), source: "cache" };
    const r = await this.resolve(want);
    const p = await this.install(r, progress);
    this.prune(r.version);
    return { version: r.version, path: p, source: "download" };
  }

  /** A release newer than the newest installed one, or undefined. */
  async checkForUpdate(): Promise<Resolved | undefined> {
    const r = await this.resolve("latest");
    const cur = this.installedVersions()[0];
    return cur === undefined || compareVersions(r.version, cur) > 0 ? r : undefined;
  }

  /** Keeps `current` and the newest other version; removes the other versions (temp dirs of an install in progress stay). */
  prune(current: string): void {
    const keep = new Set([current, ...this.installedVersions().filter((v) => v !== current).slice(0, 1)]);
    let names: string[] = [];
    try {
      names = fs.readdirSync(this.root);
    } catch {
      return;
    }
    for (const n of names) {
      if (keep.has(n) || n.startsWith(".")) continue;
      try {
        fs.rmSync(path.join(this.root, n), { recursive: true, force: true });
        this.log(`removed ${n} from ${this.root}`);
      } catch (e) {
        this.log(`cannot remove ${n}: ${(e as Error).message}`);
      }
    }
  }
}

/** Whether the background update check is due (at most once per `periodMs`). */
/**
 * The boink release that `boink.version` asks for: empty means the extension's own version
 * (the Boink release the extension ships with), else "latest" or a tag as given.
 */
export function wantedVersion(setting: string | undefined, extensionVersion: string): string {
  const v = (setting ?? "").trim();
  return v === "" ? extensionVersion : v;
}

/** The daily update check runs only when `boink.version` is "latest". */
export function updatesFollowLatest(setting: string | undefined): boolean {
  return (setting ?? "").trim() === "latest";
}

export function updateCheckDue(lastMs: number | undefined, nowMs: number, periodMs = 24 * 3600 * 1000): boolean {
  return lastMs === undefined || nowMs - lastMs >= periodMs || nowMs < lastMs;
}

/** `name` on PATH (with PATHEXT on Windows), or undefined. */
export function findOnPath(name: string, env: NodeJS.ProcessEnv = process.env, platform = process.platform): string | undefined {
  const dirs = (env.PATH ?? env.Path ?? "").split(path.delimiter).filter(Boolean);
  const exts = platform === "win32" ? (env.PATHEXT ?? ".EXE;.CMD;.BAT").split(";").map((e) => e.toLowerCase()) : [""];
  for (const d of dirs) {
    for (const e of exts) {
      const p = path.join(d, name + e);
      try {
        if (fs.statSync(p).isFile()) return p;
      } catch {
        // not here
      }
    }
  }
  return undefined;
}
