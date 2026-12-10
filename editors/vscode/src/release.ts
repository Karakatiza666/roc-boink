// Pure parts of the boink binary manager: targets, release and manifest selection, checks.
import { createHash } from "node:crypto";

export type Target = "x86_64-linux" | "aarch64-linux" | "x86_64-windows" | "aarch64-macos";

/** The release target of a Node platform/arch, or undefined when boink has no build for it. */
export function targetFor(platform: string, arch: string): Target | undefined {
  if (platform === "linux" && arch === "x64") return "x86_64-linux";
  if (platform === "linux" && arch === "arm64") return "aarch64-linux";
  if (platform === "win32" && arch === "x64") return "x86_64-windows";
  if (platform === "darwin" && arch === "arm64") return "aarch64-macos";
  return undefined;
}

export function exeName(platform: string): string {
  return platform === "win32" ? "boink.exe" : "boink";
}

export interface GhAsset {
  name: string;
  browser_download_url: string;
}
export interface GhRelease {
  tag_name: string;
  draft: boolean;
  prerelease: boolean;
  assets: GhAsset[];
}
export interface ToolRow {
  name: string;
  kind: string;
  target: string;
  file: string;
  url: string;
  sha256: string;
  bytes: number;
}

/** Orders version tags newest first ("v" prefix ignored; numeric parts compared as numbers). */
export function compareVersions(a: string, b: string): number {
  const pa = a.replace(/^v/, "").split(/[.+-]/);
  const pb = b.replace(/^v/, "").split(/[.+-]/);
  for (let i = 0; i < Math.max(pa.length, pb.length); i++) {
    const x = pa[i] ?? "";
    const y = pb[i] ?? "";
    if (x === y) continue;
    const nx = /^\d+$/.test(x) ? Number(x) : NaN;
    const ny = /^\d+$/.test(y) ? Number(y) : NaN;
    if (!isNaN(nx) && !isNaN(ny)) return nx - ny;
    // A pre-release part ("0.1.0-rc1") sorts before the plain release ("0.1.0").
    if (x === "") return 1;
    if (y === "") return -1;
    return x < y ? -1 : 1;
  }
  return 0;
}

/** The tool row of `target` in a release manifest.json, or undefined (e.g. 0.0.1 has none). */
export function toolRow(manifest: unknown, target: Target): ToolRow | undefined {
  const files = (manifest as { files?: unknown })?.files;
  if (!Array.isArray(files)) return undefined;
  const r = files.find(
    (f) => f && typeof f === "object" && f.kind === "tool" && f.target === target,
  ) as ToolRow | undefined;
  if (!r || typeof r.url !== "string" || typeof r.sha256 !== "string" || typeof r.bytes !== "number") {
    return undefined;
  }
  return r;
}

/** The archive name of scripts/release-tools.sh: boink-VERSION-TARGET.tar.gz (VERSION without a "v"). */
export function archiveName(tag: string, target: Target): string {
  return `boink-${tag.replace(/^v/, "")}-${target}.tar.gz`;
}

/** Candidate releases for `want` ("latest" or a tag), newest first: no drafts; "latest" skips pre-releases. */
export function candidates(releases: GhRelease[], want: string): GhRelease[] {
  if (want !== "latest") {
    const norm = (t: string) => t.replace(/^v/, "");
    return releases.filter((r) => !r.draft && norm(r.tag_name) === norm(want));
  }
  return releases
    .filter((r) => !r.draft && !r.prerelease)
    .sort((a, b) => compareVersions(b.tag_name, a.tag_name));
}

export function manifestAsset(r: GhRelease): GhAsset | undefined {
  return r.assets.find((a) => a.name === "manifest.json");
}

/** Throws when `data` does not have the row's size and sha256. */
export function verify(data: Buffer, row: Pick<ToolRow, "bytes" | "sha256" | "file">): void {
  if (data.length !== row.bytes) {
    throw new Error(`${row.file}: ${data.length} bytes, the manifest says ${row.bytes}`);
  }
  const got = createHash("sha256").update(data).digest("hex");
  if (got !== row.sha256.toLowerCase()) {
    throw new Error(`${row.file}: sha256 ${got} does not match the manifest's ${row.sha256}`);
  }
}
