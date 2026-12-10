import { test } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { GhRelease, candidates, compareVersions, exeName, targetFor, toolRow, verify } from "../../src/release";
import { updateCheckDue, updatesFollowLatest, wantedVersion } from "../../src/boink-binary";

test("target mapping", () => {
  assert.equal(targetFor("linux", "x64"), "x86_64-linux");
  assert.equal(targetFor("linux", "arm64"), "aarch64-linux");
  assert.equal(targetFor("win32", "x64"), "x86_64-windows");
  assert.equal(targetFor("darwin", "arm64"), "aarch64-macos");
  assert.equal(targetFor("darwin", "x64"), undefined);
  assert.equal(targetFor("win32", "arm64"), undefined);
  assert.equal(targetFor("freebsd", "x64"), undefined);
  assert.equal(exeName("win32"), "boink.exe");
  assert.equal(exeName("linux"), "boink");
});

test("version order", () => {
  const v = ["0.0.1", "0.0.10", "v0.0.2", "0.1.0-rc1", "0.1.0"].sort((a, b) => compareVersions(b, a));
  assert.deepEqual(v, ["0.1.0", "0.1.0-rc1", "0.0.10", "v0.0.2", "0.0.1"]);
});

const row = (target: string) => ({
  name: `boink-${target}`, kind: "tool", target, file: `boink-0.0.2-${target}.tar.gz`,
  url: `https://x/boink-0.0.2-${target}.tar.gz`, sha256: "ab", bytes: 3,
});

test("tool row selection; 0.0.1 has no tool rows", () => {
  const m002 = { files: [{ name: "web", kind: "platform", url: "u" }, row("x86_64-linux"), row("aarch64-macos")] };
  assert.equal(toolRow(m002, "x86_64-linux")?.file, "boink-0.0.2-x86_64-linux.tar.gz");
  assert.equal(toolRow(m002, "x86_64-windows"), undefined);
  const m001 = { version: "0.0.1", files: [{ name: "web", kind: "platform", url: "u", sha256: "s", bytes: 1 }] };
  assert.equal(toolRow(m001, "x86_64-linux"), undefined);
  assert.equal(toolRow(null, "x86_64-linux"), undefined);
  assert.equal(toolRow({ files: [{ ...row("x86_64-linux"), bytes: "3" }] }, "x86_64-linux"), undefined);
});

test("release candidates", () => {
  const r = (tag_name: string, draft = false, prerelease = false): GhRelease => ({ tag_name, draft, prerelease, assets: [] });
  const rs = [r("0.0.1"), r("0.0.3", true), r("0.0.2"), r("0.0.4-rc", false, true)];
  assert.deepEqual(candidates(rs, "latest").map((x) => x.tag_name), ["0.0.2", "0.0.1"]);
  assert.deepEqual(candidates(rs, "0.0.1").map((x) => x.tag_name), ["0.0.1"]);
  assert.deepEqual(candidates(rs, "v0.0.1").map((x) => x.tag_name), ["0.0.1"]);
  assert.deepEqual(candidates(rs, "0.0.4-rc").map((x) => x.tag_name), ["0.0.4-rc"]);
  assert.deepEqual(candidates(rs, "0.0.3"), []);
});

test("sha256 and bytes verification", () => {
  const data = Buffer.from("abc");
  const sha256 = createHash("sha256").update(data).digest("hex");
  verify(data, { file: "f", bytes: 3, sha256 });
  verify(data, { file: "f", bytes: 3, sha256: sha256.toUpperCase() });
  assert.throws(() => verify(data, { file: "f", bytes: 4, sha256 }), /3 bytes, the manifest says 4/);
  assert.throws(() => verify(data, { file: "f", bytes: 3, sha256: "0".repeat(64) }), /does not match/);
});

test("update check at most once per day", () => {
  const day = 24 * 3600 * 1000;
  assert.equal(updateCheckDue(undefined, 5), true);
  assert.equal(updateCheckDue(1000, 1000 + day - 1), false);
  assert.equal(updateCheckDue(1000, 1000 + day), true);
  assert.equal(updateCheckDue(5000, 1000), true);
});

test("boink.version: empty is the extension's own version; only latest follows updates", () => {
  assert.equal(wantedVersion(undefined, "0.0.2"), "0.0.2");
  assert.equal(wantedVersion("", "0.0.2"), "0.0.2");
  assert.equal(wantedVersion("  ", "0.0.2"), "0.0.2");
  assert.equal(wantedVersion("latest", "0.0.2"), "latest");
  assert.equal(wantedVersion("0.0.3", "0.0.2"), "0.0.3");
  assert.equal(updatesFollowLatest("latest"), true);
  assert.equal(updatesFollowLatest(""), false);
  assert.equal(updatesFollowLatest(undefined), false);
  assert.equal(updatesFollowLatest("0.0.2"), false);
});
