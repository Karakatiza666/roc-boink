// Document symbols and folding ranges of .boink files, from src/scan.ts.
import * as vscode from "vscode";
import { Range, Sym, SymKind, scan } from "./scan";

const KIND: Record<SymKind, vscode.SymbolKind> = {
  script: vscode.SymbolKind.Module,
  style: vscode.SymbolKind.Namespace,
  function: vscode.SymbolKind.Function,
  value: vscode.SymbolKind.Variable,
  type: vscode.SymbolKind.Struct,
  snippet: vscode.SymbolKind.Method,
  block: vscode.SymbolKind.Namespace,
};

const range = (r: Range) => new vscode.Range(r.start.line, r.start.character, r.end.line, r.end.character);

function toSymbol(s: Sym): vscode.DocumentSymbol {
  const full = range(s.range);
  const sel = range(s.selection);
  const d = new vscode.DocumentSymbol(s.name, s.detail, KIND[s.kind], full, full.contains(sel) ? sel : full);
  d.children = s.children.map(toSymbol);
  return d;
}

export class BoinkSymbols implements vscode.DocumentSymbolProvider, vscode.FoldingRangeProvider {
  provideDocumentSymbols(doc: vscode.TextDocument): vscode.DocumentSymbol[] {
    return scan(doc.getText()).symbols.map(toSymbol);
  }
  provideFoldingRanges(doc: vscode.TextDocument): vscode.FoldingRange[] {
    return scan(doc.getText()).folds.map(
      (f) => new vscode.FoldingRange(f.start, f.end, f.kind === "comment" ? vscode.FoldingRangeKind.Comment : undefined),
    );
  }
}
