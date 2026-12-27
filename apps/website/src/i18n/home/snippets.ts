import type { IntegrationSnippet } from "../types";

const CLI_SNIPPET_CODE = `# Inspect metadata and convert DOCX to PDF
wasmoffice inspect report.docx --mode full
wasmoffice convert report.docx --to pdf --out output.pdf

# Render page 1 to high-DPI PNG
wasmoffice render output.pdf --page 1 --scale 2 --out cover.png`;

export const integrationSnippets: readonly IntegrationSnippet[] = [
  {
    id: "react",
    label: "React",
    installCmd: "npm i @wasmoffice/react",
    language: "tsx",
    code: `import { DocxEditor } from "@wasmoffice/react/docx";

export function App({ file }: { file: Uint8Array }) {
  return (
    <DocxEditor
      document={{ name: "report.docx", bytes: file }}
      locale="en-US"
      theme="dark"
      onSave={(doc) => saveFile(doc.name, doc.bytes)}
    />
  );
}`,
  },
  {
    id: "vue",
    label: "Vue",
    installCmd: "npm i @wasmoffice/web-element @wasmoffice/wasm",
    language: "vue",
    code: `<script setup lang="ts">
import { registerWasmOfficeEditor } from "@wasmoffice/web-element/vue";

registerWasmOfficeEditor();
</script>

<template>
  <wasmoffice-editor
    format="docx"
    locale="en-US"
    theme="dark"
    style="display: block; height: 680px"
  />
</template>`,
  },
  {
    id: "svelte",
    label: "Svelte",
    installCmd: "npm i @wasmoffice/web-element @wasmoffice/wasm",
    language: "svelte",
    code: `<script lang="ts">
  import { registerWasmOfficeEditor } from "@wasmoffice/web-element/svelte";

  registerWasmOfficeEditor();
</script>

<wasmoffice-editor
  format="docx"
  locale="en-US"
  theme="dark"
  style="display: block; height: 680px"
></wasmoffice-editor>`,
  },
  {
    id: "solid",
    label: "Solid",
    installCmd: "npm i @wasmoffice/web-element @wasmoffice/wasm",
    language: "tsx",
    code: `import { registerWasmOfficeEditor } from "@wasmoffice/web-element/solid";

registerWasmOfficeEditor();

export function App() {
  return (
    <wasmoffice-editor
      format="docx"
      locale="en-US"
      theme="dark"
      style={{ display: "block", height: "680px" }}
    />
  );
}`,
  },
  {
    id: "web",
    label: "TypeScript",
    installCmd: "npm i @wasmoffice/docx",
    language: "ts",
    code: `import { mountEditor } from "@wasmoffice/docx/web";

const editor = await mountEditor(document.getElementById("app")!, {
  document: { name: "untitled.docx", blank: true },
  locale: "en-US",
  theme: "dark",
  onSave: (doc) => saveToLocal(doc.name, doc.bytes),
});`,
  },
  {
    id: "node",
    label: "Node.js",
    installCmd: "npm i @wasmoffice/node",
    language: "ts",
    code: `import { writeFile } from "node:fs/promises";
import { Docx } from "@wasmoffice/node";

const doc = await Docx.open("template.docx");
await doc.fillTemplate({ client: "Nova Labs", date: "2026-12-21" });
await writeFile("output.pdf", await doc.exportPdf());
await doc.close();`,
  },
  {
    id: "moonbit",
    label: "MoonBit",
    installCmd: "moon add wasmoffice/sdk@0.0.5",
    language: "moonbit",
    code: `let doc = @docx.DocxSession::create()
defer doc.close()

ignore(doc.replace_range_at_start("Hello from MoonBit"))
let saved = doc.save()
let reopened = @docx.DocxSession::open(saved)
defer reopened.close()`,
  },
  {
    id: "python",
    label: "Python",
    installCmd: "pip install wasmoffice",
    language: "python",
    code: `from pathlib import Path
from wasmoffice import open_document

with open_document("template.docx") as doc:
    doc.call_json({
        "operation": "fillDocxTemplate",
        "revision": 0,
        "entries": [{"key": "client", "value": "Nova Labs"}],
    })
    res = doc.call_json({"operation": "exportDocxPdf"})
    Path("output.pdf").write_bytes(doc.take_output(res["bytes"]) or b"")`,
  },
  {
    id: "rust",
    label: "Rust",
    installCmd: "cargo add wasmoffice",
    language: "rust",
    code: `use std::fs;
use serde_json::json;
use wasmoffice::{Engine, Format};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let engine = Engine::init()?;
    let doc = engine.open_session(Format::Docx)?;
    let budget = doc.call_json(&json!({ "operation": "budget" }), &[])?;
    doc.call_json(&json!({ "operation": "createDocx", "budget": budget }), &[])?;
    let (_, pdf) = doc.call_json_take_output(
        &json!({ "operation": "exportDocxPdf" }),
        &[],
        "bytes",
    )?;
    fs::write("output.pdf", pdf)?;
    Ok(())
}`,
  },
  {
    id: "go",
    label: "Go",
    installCmd: "go get github.com/elliothux/wasmoffice/bindings/go@v0.0.5",
    language: "go",
    code: `package main

import (
    "os"
    // v0.0.5: "github.com/elliothux/wasmoffice/bindings/go"
    "wasmoffice.dev/sdk"
)

func main() {
    doc, _ := wasmoffice.OpenSession(wasmoffice.FormatDocx)
    defer doc.Close()
    budget, _ := doc.CallJSON(map[string]any{"operation": "budget"})
    _, _ = doc.CallJSON(map[string]any{"operation": "createDocx", "budget": budget})
    res, _ := wasmoffice.Execute[struct{ Bytes int32 \`json:"bytes"\` }](
        doc, map[string]any{"operation": "exportDocxPdf"},
    )
    pdf, _, _ := doc.TakeOutput(res.Bytes)
    _ = os.WriteFile("output.pdf", pdf, 0o644)
}`,
  },
  {
    id: "swift",
    label: "Swift",
    installCmd: "swift package add-dependency https://wasmoffice.dev/wasmoffice.git --from 0.0.5",
    language: "swift",
    code: `import Foundation
import WasmOffice

let doc = try WasmOfficeSession(format: .docx)
defer { doc.close() }
let budgetRaw = try doc.callJSON(#"{"operation":"budget"}"#)
let budget = (try JSONSerialization.jsonObject(with: Data(budgetRaw.utf8)) as? [String: Any])?["value"] ?? [:]
let req = try JSONSerialization.data(withJSONObject: ["operation": "createDocx", "budget": budget])
_ = try doc.callJSON(requestData: req)
_ = try doc.callJSON(#"{"operation":"saveDocx"}"#)
if let bytes = try doc.takeOutput(slot: 0) {
    try bytes.write(to: URL(fileURLWithPath: "output.docx"))
}`,
  },
  {
    id: "java",
    label: "Java",
    installCmd: 'implementation("dev.wasmoffice:wasmoffice:0.0.5")',
    installPrefix: "gradle",
    language: "java",
    code: `import dev.wasmoffice.*;
import java.nio.file.*;

var engine = WasmOfficeEngine.load();
try (var doc = engine.openSession(Format.DOCX)) {
    String budget = doc.callJson("{\\"operation\\":\\"budget\\"}");
    String bVal = budget.substring(budget.indexOf("\\"value\\":") + 8, budget.length() - 1);
    doc.callJson("{\\"operation\\":\\"createDocx\\",\\"budget\\":" + bVal + "}");
    doc.callJson("{\\"operation\\":\\"saveDocx\\"}");
    Files.write(Path.of("output.docx"), doc.takeOutput(0).orElseThrow());
}`,
  },
  {
    id: "csharp",
    label: "C#",
    installCmd: "dotnet add package WasmOffice && dotnet add package WasmOffice.Native.linux-x64",
    language: "csharp",
    code: `using WasmOffice;

var engine = WasmOfficeEngine.Load();
using var doc = engine.OpenSession(WasmOfficeFormat.Docx);
string budget = doc.CallJson("{\\"operation\\":\\"budget\\"}");
string bVal = budget[(budget.IndexOf("\\"value\\":", StringComparison.Ordinal) + 8)..^1];
doc.CallJson($"{{\\"operation\\":\\"createDocx\\",\\"budget\\":{bVal}}}");
doc.CallJson("{\\"operation\\":\\"saveDocx\\"}");
await File.WriteAllBytesAsync("output.docx", doc.TakeOutput(0)!);`,
  },
  {
    id: "dart",
    label: "Dart",
    installCmd: "dart pub add wasmoffice",
    language: "dart",
    code: `import 'dart:io';
import 'package:wasmoffice/wasmoffice.dart';

void main() {
  final engine = WasmOfficeEngine.open();
  final doc = engine.openBytes(
    WasmOfficeFormat.docx,
    File('report.docx').readAsBytesSync(),
  );
  final res = doc.callJson({'operation': 'exportDocxPdf'}) as Map<String, Object?>;
  File('output.pdf').writeAsBytesSync(doc.takeOutput(res['bytes']! as int)!);
  doc.dispose();
}`,
  },
  {
    id: "ruby",
    label: "Ruby",
    installCmd: "gem install wasmoffice",
    language: "ruby",
    code: `require "json"
require "wasmoffice"

WasmOffice.load.open_session(WasmOffice::Format::DOCX) do |doc|
  budget = JSON.parse(doc.call_json(operation: "budget"))["value"]
  doc.call_json(operation: "createDocx", budget: budget)
  doc.call_json(operation: "saveDocx")
  File.binwrite("output.docx", doc.take_output(0))
end`,
  },
  {
    id: "elixir",
    label: "Elixir",
    installCmd: '{:wasmoffice, "~> 0.0.5"}',
    installPrefix: "mix.exs",
    language: "elixir",
    code: `alias WasmOffice.Session

docx =
  WasmOffice.with_session(:docx, fn doc ->
    {:ok, raw} = Session.call_json(doc, %{operation: "budget"})
    budget = Jason.decode!(raw)["value"]
    {:ok, _} = Session.call_json(doc, %{operation: "createDocx", budget: budget})
    {:ok, _} = Session.call_json(doc, %{operation: "saveDocx"})
    {:ok, bytes} = Session.take_output(doc, 0)
    bytes
  end)

File.write!("output.docx", docx)`,
  },
  {
    id: "homebrew",
    label: "Homebrew",
    installCmd: "brew install elliothux/tap/wasmoffice",
    language: "bash",
    code: CLI_SNIPPET_CODE,
  },
  {
    id: "scoop",
    label: "Scoop",
    installCmd: "scoop bucket add elliothux https://github.com/elliothux/scoop-bucket && scoop install elliothux/wasmoffice",
    language: "bash",
    code: CLI_SNIPPET_CODE,
  },
  {
    id: "winget",
    label: "Winget",
    installCmd: "winget install elliothux.WasmOffice",
    installPrefix: "pr #518515",
    language: "bash",
    code: CLI_SNIPPET_CODE,
  },
  {
    id: "deb",
    label: ".deb",
    installCmd: "curl -fsSLO https://github.com/elliothux/wasmoffice/releases/download/v0.0.5/wasmoffice_0.0.5_amd64.deb && sudo dpkg -i wasmoffice_0.0.5_amd64.deb",
    language: "bash",
    code: CLI_SNIPPET_CODE,
  },
  {
    id: "rpm",
    label: ".rpm",
    installCmd: "sudo rpm -i https://github.com/elliothux/wasmoffice/releases/download/v0.0.5/wasmoffice-0.0.5-1.x86_64.rpm",
    language: "bash",
    code: CLI_SNIPPET_CODE,
  },
  {
    id: "cargo",
    label: "Cargo",
    installCmd: "cargo install wasmoffice-cli",
    language: "bash",
    code: CLI_SNIPPET_CODE,
  },
  {
    id: "releases",
    label: "Releases",
    installCmd: "curl -fsSL https://github.com/elliothux/wasmoffice/releases/download/v0.0.5/wasmoffice-cli-linux-x64.tar.gz | tar -xz",
    language: "bash",
    code: CLI_SNIPPET_CODE,
  },
];
