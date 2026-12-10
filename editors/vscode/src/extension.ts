import * as fs from "node:fs";
import * as os from "node:os";
import * as vscode from "vscode";
import { LanguageClient, LanguageClientOptions, ServerOptions, State } from "vscode-languageclient/node";
import { BoinkError, BoinkManager, findOnPath, updateCheckDue, updatesFollowLatest, wantedVersion } from "./boink-binary";
import { exeName } from "./release";
import { BoinkSymbols } from "./providers";

const SELECTOR = [
  { scheme: "file", language: "boink" },
  { scheme: "untitled", language: "boink" },
] satisfies vscode.DocumentFilter[];
const LAST_CHECK = "boink.lastUpdateCheck";
const RESTART_KEYS = ["boink.path", "boink.version", "boink.download.enabled", "boink.releaseRepo", "boink.roc.path", "boink.lsp"];

interface Binary {
  path: string;
  version: string;
  source: "boink.path" | "managed (cached)" | "managed (downloaded)" | "PATH";
}

let ext: Extension | undefined;

export async function activate(context: vscode.ExtensionContext): Promise<void> {
  ext = new Extension(context);
  await ext.start();
}

export async function deactivate(): Promise<void> {
  await ext?.stop();
}

class Extension {
  private readonly out = vscode.window.createOutputChannel("Boink");
  private readonly status = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right, 100);
  private client: LanguageClient | undefined;
  private binary: Binary | undefined;
  private state: "starting" | "running" | "stopped" | "error" = "stopped";
  private error = "";
  private busy: Promise<void> = Promise.resolve();

  constructor(private readonly ctx: vscode.ExtensionContext) {
    const sym = new BoinkSymbols();
    this.status.command = "boink.showOutput";
    ctx.subscriptions.push(
      this.out,
      this.status,
      vscode.languages.registerDocumentSymbolProvider(SELECTOR, sym, { label: "Boink" }),
      vscode.languages.registerFoldingRangeProvider(SELECTOR, sym),
      vscode.commands.registerCommand("boink.restartServer", () => this.serial(() => this.restart())),
      vscode.commands.registerCommand("boink.updateBinary", () => this.serial(() => this.checkUpdate(true))),
      vscode.commands.registerCommand("boink.showOutput", () => this.out.show(true)),
      vscode.commands.registerCommand("boink.showBinaryInfo", () => this.showInfo()),
      vscode.window.onDidChangeActiveTextEditor(() => this.render()),
      vscode.workspace.onDidChangeConfiguration((e) => {
        if (RESTART_KEYS.some((k) => e.affectsConfiguration(k))) {
          this.log("settings changed; restarting the language server");
          void this.serial(() => this.restart());
        }
      }),
    );
  }

  private log(msg: string): void {
    this.out.appendLine(`[${new Date().toLocaleTimeString()}] ${msg}`);
  }

  private cfg(): vscode.WorkspaceConfiguration {
    return vscode.workspace.getConfiguration("boink");
  }

  /** Runs start/stop/update steps one after the other. */
  private serial(f: () => Promise<void>): Promise<void> {
    this.busy = this.busy.then(f, f).catch((e) => this.log(`error: ${(e as Error).message}`));
    return this.busy;
  }

  private manager(): BoinkManager {
    return new BoinkManager({
      storageDir: this.ctx.globalStorageUri.fsPath,
      repo: this.cfg().get<string>("releaseRepo") || "Karakatiza666/roc-boink",
      log: (m) => this.log(m),
    });
  }

  private render(): void {
    const ed = vscode.window.activeTextEditor;
    if (!ed || ed.document.languageId !== "boink") {
      this.status.hide();
      return;
    }
    const v = this.binary ? `boink ${this.binary.version}` : "boink";
    const icon = { starting: "$(sync~spin)", running: "$(check)", stopped: "$(circle-slash)", error: "$(error)" }[this.state];
    this.status.text = `${icon} ${v}`;
    this.status.tooltip =
      `Boink language server: ${this.state}` +
      (this.binary ? `\n${this.binary.path} (${this.binary.source})` : "") +
      (this.error ? `\n${this.error}` : "") +
      "\nClick to show the output";
    this.status.backgroundColor = this.state === "error" ? new vscode.ThemeColor("statusBarItem.errorBackground") : undefined;
    this.status.show();
  }

  private setState(s: Extension["state"], error = ""): void {
    this.state = s;
    this.error = error;
    this.render();
  }

  start(): Promise<void> {
    return this.serial(() => this.doStart());
  }

  private async doStart(): Promise<void> {
    this.setState("starting");
    const bin = await this.resolveBinary();
    if (!bin) return;
    this.binary = bin;
    this.log(`boink ${bin.version} from ${bin.source}: ${bin.path}`);
    const serverOptions: ServerOptions = { command: bin.path, args: ["lsp"] };
    const clientOptions: LanguageClientOptions = {
      documentSelector: SELECTOR,
      outputChannel: this.out,
      initializationOptions: this.initOptions(),
    };
    const client = new LanguageClient("boink", "Boink", serverOptions, clientOptions);
    client.onDidChangeState((e) => {
      if (e.newState === State.Running) this.setState("running");
      else if (e.newState === State.Stopped && this.state !== "error") this.setState("stopped");
    });
    this.client = client;
    try {
      await client.start();
      this.setState("running");
    } catch (e) {
      this.setState("error", (e as Error).message);
      this.log(`the language server did not start: ${(e as Error).message}`);
    }
    if (bin.source === "managed (cached)" && updatesFollowLatest(this.cfg().get<string>("version"))) {
      void this.serial(() => this.checkUpdate(false));
    }
  }

  async stop(): Promise<void> {
    const c = this.client;
    this.client = undefined;
    if (c) {
      try {
        await c.stop(5000);
      } catch (e) {
        this.log(`stop: ${(e as Error).message}`);
      }
    }
    this.setState("stopped");
  }

  private async restart(): Promise<void> {
    await this.stop();
    await this.doStart();
  }

  private initOptions(): Record<string, unknown> {
    const c = this.cfg();
    const o: Record<string, unknown> = {};
    const roc = c.get<string>("roc.path");
    if (roc) o.roc = expandHome(roc);
    for (const k of ["debounceMs", "checkTimeoutMs"]) {
      const v = c.get<number | null>(`lsp.${k}`);
      if (typeof v === "number") o[k] = v;
    }
    return o;
  }

  /** boink.path, else the managed download, else PATH. */
  private async resolveBinary(): Promise<Binary | undefined> {
    const c = this.cfg();
    const explicit = c.get<string>("path");
    if (explicit) {
      const p = expandHome(explicit);
      if (fs.existsSync(p)) return { path: p, version: "unknown", source: "boink.path" };
      return this.fail(`"boink.path" is ${p}, which does not exist`);
    }
    let why = "";
    if (c.get<boolean>("download.enabled", true)) {
      const want = wantedVersion(c.get<string>("version"), this.ctx.extension.packageJSON.version as string);
      const m = this.manager();
      try {
        const r = await vscode.window.withProgress(
          { location: vscode.ProgressLocation.Notification, title: "Boink", cancellable: false },
          (p) => {
            let last = 0;
            return m.ensure(want, (message, fraction) => {
              const inc = fraction === undefined ? undefined : Math.max(0, fraction * 100 - last);
              if (fraction !== undefined) last = fraction * 100;
              p.report({ message, increment: inc });
            });
          },
        );
        return { path: r.path, version: r.version, source: r.source === "cache" ? "managed (cached)" : "managed (downloaded)" };
      } catch (e) {
        why = (e as Error).message;
        this.log(`managed boink: ${why}`);
        if (e instanceof BoinkError && e.kind === "unsupported") void vscode.window.showWarningMessage(`Boink: ${why}`);
      }
    }
    const onPath = findOnPath(exeName(process.platform).replace(/\.exe$/, ""));
    if (onPath) {
      if (why) this.log(`using boink from PATH (${onPath})`);
      return { path: onPath, version: "unknown", source: "PATH" };
    }
    return this.fail(why ? `${why}, and boink is not on PATH` : "boink is not on PATH and downloads are off");
  }

  private fail(msg: string): undefined {
    this.setState("error", msg);
    this.log(msg);
    void vscode.window.showErrorMessage(`Boink: ${msg}`, "Set boink.path", "Retry", "Show Output").then((a) => {
      if (a === "Set boink.path") void vscode.commands.executeCommand("workbench.action.openSettings", "boink.path");
      else if (a === "Retry") void this.serial(() => this.restart());
      else if (a === "Show Output") this.out.show(true);
    });
    return undefined;
  }

  /** Looks for a newer release (in the background at most once per 24 h) and offers to install it. */
  private async checkUpdate(manual: boolean): Promise<void> {
    const c = this.cfg();
    const managed = !c.get<string>("path") && c.get<boolean>("download.enabled", true);
    if (!managed) {
      if (manual) void vscode.window.showInformationMessage("Boink: boink is not managed by the extension (boink.path is set or downloads are off).");
      return;
    }
    if (!updatesFollowLatest(c.get<string>("version"))) {
      const pin = wantedVersion(c.get<string>("version"), this.ctx.extension.packageJSON.version as string);
      if (manual) void vscode.window.showInformationMessage(`Boink: boink.version pins ${pin}; set it to "latest" to update.`);
      return;
    }
    const now = Date.now();
    if (!manual && !updateCheckDue(this.ctx.globalState.get<number>(LAST_CHECK), now)) return;
    await this.ctx.globalState.update(LAST_CHECK, now);
    const m = this.manager();
    let r;
    try {
      r = await m.checkForUpdate();
    } catch (e) {
      this.log(`update check: ${(e as Error).message}`);
      if (manual) void vscode.window.showErrorMessage(`Boink: ${(e as Error).message}`);
      return;
    }
    if (!r) {
      this.log("boink is up to date");
      if (manual) void vscode.window.showInformationMessage(`Boink: boink ${m.installedVersions()[0] ?? ""} is the newest release.`);
      return;
    }
    const pick = manual
      ? "Update now"
      : await vscode.window.showInformationMessage(`Boink: boink ${r.version} is available.`, "Update now", "Later");
    if (pick !== "Update now") return;
    try {
      await vscode.window.withProgress(
        { location: vscode.ProgressLocation.Notification, title: "Boink" },
        (p) => m.install(r, (message) => p.report({ message })),
      );
      m.prune(r.version);
    } catch (e) {
      void vscode.window.showErrorMessage(`Boink: ${(e as Error).message}`);
      return;
    }
    await this.restart();
  }

  private showInfo(): void {
    const b = this.binary;
    const lines = b
      ? [`boink ${b.version}`, `from: ${b.source}`, `path: ${b.path}`, `server: ${this.state}${this.error ? ` (${this.error})` : ""}`]
      : [`no boink binary (${this.state}${this.error ? `: ${this.error}` : ""})`];
    const installed = this.manager().installedVersions();
    if (installed.length) lines.push(`managed versions: ${installed.join(", ")} in ${this.manager().root}`);
    for (const l of lines) this.log(l);
    void vscode.window.showInformationMessage(`Boink: ${lines.join(" · ")}`, "Show Output").then((a) => {
      if (a) this.out.show(true);
    });
  }
}

function expandHome(p: string): string {
  return p === "~" || p.startsWith("~/") ? os.homedir() + p.slice(1) : p;
}
