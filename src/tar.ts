// A small reader of .tar.gz archives: enough to take one regular file out of a boink release
// archive (ustar, with GNU long names and pax `path` records), without a tar dependency.
import { gunzipSync } from "node:zlib";

export interface TarEntry {
  name: string;
  type: "file" | "directory" | "other";
  mode: number;
  data: Buffer;
}

function cstr(b: Buffer, off: number, len: number): string {
  const s = b.subarray(off, off + len);
  const z = s.indexOf(0);
  return (z < 0 ? s : s.subarray(0, z)).toString("utf8");
}

function octal(b: Buffer, off: number, len: number): number {
  const s = cstr(b, off, len).trim();
  if (s === "") return 0;
  if (!/^[0-7]+$/.test(s)) throw new Error(`tar: bad number field "${s}"`);
  return parseInt(s, 8);
}

/** Rejects absolute names, drive letters, backslashes and `..` parts; strips a leading `./`. */
export function safeName(name: string): string {
  if (name.startsWith("/") || /^[A-Za-z]:/.test(name) || name.includes("\\")) {
    throw new Error(`tar: unsafe entry name "${name}"`);
  }
  const parts = name.split("/").filter((p) => p !== "" && p !== ".");
  if (parts.some((p) => p === "..")) throw new Error(`tar: unsafe entry name "${name}"`);
  return parts.join("/");
}

/** All entries of a tar stream. Every name is checked with safeName. */
export function readTar(tar: Buffer): TarEntry[] {
  const out: TarEntry[] = [];
  let off = 0;
  let longName: string | undefined;
  while (off + 512 <= tar.length) {
    const h = tar.subarray(off, off + 512);
    if (h.every((x) => x === 0)) break;
    let sum = 0;
    for (let i = 0; i < 512; i++) sum += i >= 148 && i < 156 ? 32 : h[i];
    if (sum !== octal(h, 148, 8)) throw new Error("tar: header checksum mismatch");
    const size = octal(h, 124, 12);
    const flag = String.fromCharCode(h[156] || 0x30);
    const dataStart = off + 512;
    if (dataStart + size > tar.length) throw new Error("tar: truncated archive");
    const data = tar.subarray(dataStart, dataStart + size);
    off = dataStart + Math.ceil(size / 512) * 512;
    if (flag === "L") {
      longName = cstr(data, 0, data.length);
      continue;
    }
    if (flag === "x") {
      const m = /(?:^|\n)\d+ path=([^\n]*)\n/.exec(data.toString("utf8"));
      if (m) longName = m[1];
      continue;
    }
    if (flag === "g") continue;
    let name = longName ?? cstr(h, 0, 100);
    if (longName === undefined && cstr(h, 257, 6) === "ustar") {
      const prefix = cstr(h, 345, 155);
      if (prefix) name = `${prefix}/${name}`;
    }
    longName = undefined;
    const type = flag === "0" || flag === "\0" || flag === "7" ? "file" : flag === "5" ? "directory" : "other";
    out.push({ name: safeName(name), type, mode: octal(h, 100, 8), data: Buffer.from(data) });
  }
  return out;
}

/** The content of the regular file `name` in a .tar.gz archive, or an error. */
export function extractFile(targz: Buffer, name: string): Buffer {
  const entries = readTar(gunzipSync(targz));
  const e = entries.find((x) => x.name === name);
  if (!e) throw new Error(`the archive has no ${name}`);
  if (e.type !== "file") throw new Error(`${name} in the archive is not a regular file`);
  return e.data;
}
