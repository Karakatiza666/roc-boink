// Runs the wasm32 copy check program and writes its lines (run.sh).
import { readFileSync, writeSync } from "node:fs";

let memory;
const env = {
  js_write: (ptr, len) => writeSync(1, new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0)),
  js_fail: (ptr, len) => {
    writeSync(2, new TextDecoder().decode(new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0)) + "\n");
    process.exit(3);
  },
};
const { instance } = await WebAssembly.instantiate(readFileSync(process.argv[2]), { env });
memory = instance.exports.memory;
process.exitCode = instance.exports.copies_run();
