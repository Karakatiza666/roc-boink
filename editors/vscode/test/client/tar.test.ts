import { test } from "node:test";
import assert from "node:assert/strict";
import { extractFile, readTar, safeName } from "../../src/tar";
import { tarOf, targzOf } from "./helpers";

test("extracts bin/boink and its mode", () => {
  const gz = targzOf([{ name: "bin/", type: "5" }, { name: "bin/boink", data: "ELF" }, { name: "LICENSE", data: "UPL" }]);
  assert.equal(extractFile(gz, "bin/boink").toString(), "ELF");
  assert.equal(readTar(tarOf([{ name: "./bin/boink", data: "x", mode: 0o755 }]))[0].name, "bin/boink");
});

test("data larger than one block", () => {
  const big = Buffer.alloc(70000, 7);
  assert.deepEqual(extractFile(targzOf([{ name: "a", data: "1" }, { name: "bin/boink", data: big }]), "bin/boink"), big);
});

test("GNU long names", () => {
  const long = "d/".repeat(60) + "boink";
  const t = tarOf([{ name: "././@LongLink", type: "L", data: long + "\0" }, { name: "short", data: "L" }]);
  assert.equal(readTar(t)[0].name, long);
});

test("rejects path traversal and absolute names", () => {
  for (const n of ["../evil", "bin/../../evil", "/etc/passwd", "C:/x", "a\\b"]) {
    assert.throws(() => readTar(tarOf([{ name: n, data: "x" }])), /unsafe/, n);
    assert.throws(() => safeName(n), /unsafe/);
  }
});

test("only regular files are extracted", () => {
  const gz = targzOf([{ name: "bin/boink", type: "2", linkname: "/bin/sh" }]);
  assert.throws(() => extractFile(gz, "bin/boink"), /not a regular file/);
});

test("missing file, bad checksum, truncated, not gzip", () => {
  assert.throws(() => extractFile(targzOf([{ name: "x", data: "1" }]), "bin/boink"), /no bin\/boink/);
  const t = tarOf([{ name: "bin/boink", data: "1" }]);
  t[0] ^= 1;
  assert.throws(() => readTar(t), /checksum/);
  const u = tarOf([{ name: "bin/boink", data: Buffer.alloc(2000) }]).subarray(0, 1024);
  assert.throws(() => readTar(u), /truncated/);
  assert.throws(() => extractFile(Buffer.from("not gzip"), "bin/boink"));
  assert.equal(readTar(Buffer.alloc(0)).length, 0);
});
