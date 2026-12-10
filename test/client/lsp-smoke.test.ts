// Spawns the local boink (`boink lsp`) and speaks LSP to it over stdio, without VS Code.
// Skipped when the boink build is not there (BOINK_BIN overrides its path).
import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as path from "node:path";
import { pathToFileURL } from "node:url";
import { spawn } from "node:child_process";
import {
  createProtocolConnection, StreamMessageReader, StreamMessageWriter,
  InitializeRequest, InitializedNotification, DidOpenTextDocumentNotification,
  PublishDiagnosticsNotification, PublishDiagnosticsParams, ShutdownRequest, ExitNotification,
} from "vscode-languageserver-protocol/node";

const REPO = path.resolve(__dirname, "../../../roc-shpadoinkle");
const BOINK = process.env.BOINK_BIN ?? path.join(REPO, "zig-out/bin/boink");
const EXAMPLE = path.join(REPO, "examples/slots_tpl/Slots.boink");
const have = fs.existsSync(BOINK) && fs.existsSync(EXAMPLE);

test("boink lsp: initialize, capabilities, diagnostics on didOpen", { skip: !have && `no ${BOINK}`, timeout: 30000 }, async () => {
  const child = spawn(BOINK, ["lsp"], { stdio: ["pipe", "pipe", "pipe"], cwd: path.dirname(EXAMPLE) });
  let stderr = "";
  child.stderr.on("data", (d) => (stderr += d));
  const conn = createProtocolConnection(new StreamMessageReader(child.stdout), new StreamMessageWriter(child.stdin));
  conn.listen();
  const killer = setTimeout(() => child.kill("SIGKILL"), 25000);
  try {
    const diags = new Promise<PublishDiagnosticsParams>((resolve) =>
      conn.onNotification(PublishDiagnosticsNotification.type, resolve),
    );
    const init = await conn.sendRequest(InitializeRequest.type, {
      processId: process.pid,
      rootUri: pathToFileURL(path.dirname(EXAMPLE)).href,
      capabilities: {},
      initializationOptions: { debounceMs: 0 },
      workspaceFolders: null,
    });
    const caps = init.capabilities;
    assert.ok(caps.hoverProvider, "hover");
    assert.ok(caps.definitionProvider, "definition");
    assert.ok(caps.completionProvider?.triggerCharacters?.includes("{"), "completion trigger {");
    const sync = caps.textDocumentSync;
    assert.equal(typeof sync === "object" ? sync.change : sync, 2, "incremental sync");
    await conn.sendNotification(InitializedNotification.type, {});
    const uri = pathToFileURL(EXAMPLE).href;
    await conn.sendNotification(DidOpenTextDocumentNotification.type, {
      textDocument: { uri, languageId: "boink", version: 1, text: fs.readFileSync(EXAMPLE, "utf8") + "\n<p>{nope_not_defined}</p>\n" },
    });
    const d = await diags;
    assert.equal(d.uri, uri);
    assert.ok(Array.isArray(d.diagnostics));
    await conn.sendRequest(ShutdownRequest.type);
    await conn.sendNotification(ExitNotification.type);
  } catch (e) {
    throw new Error(`${(e as Error).message}\nstderr: ${stderr.slice(-2000)}`);
  } finally {
    clearTimeout(killer);
    conn.dispose();
    if (child.exitCode === null) child.kill("SIGKILL");
  }
});
