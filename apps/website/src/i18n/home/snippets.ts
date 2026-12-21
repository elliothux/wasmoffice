import type { IntegrationSnippet } from "../types";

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
    id: "python",
    label: "Python",
    installCmd: "pip install wasmoffice",
    language: "python",
    code: `from pathlib import Path
from wasmoffice import Docx

with Docx.open("template.docx") as doc:
    doc.fill_template({"client": "Nova Labs", "date": "2026-12-21"})
    Path("output.pdf").write_bytes(doc.export_pdf())`,
  },
  {
    id: "rust",
    label: "Rust",
    installCmd: "cargo add wasmoffice",
    language: "rust",
    code: `use std::fs;
use wasmoffice::{Docx, Value};

fn main() -> wasmoffice::Result<()> {
    let mut doc = Docx::open("template.docx")?;
    doc.fill_template([
        ("client", Value::from("Nova Labs")),
        ("date", Value::from("2026-12-21")),
    ])?;
    fs::write("output.pdf", doc.export_pdf()?)?;
    Ok(())
}`,
  },
  {
    id: "go",
    label: "Go",
    installCmd: "go get wasmoffice.dev/sdk",
    language: "go",
    code: `package main

import (
    "os"
    "wasmoffice.dev/sdk"
)

func main() {
    doc, _ := wasmoffice.OpenDocx("template.docx")
    defer doc.Close()
    _ = doc.FillTemplate(map[string]any{
        "client": "Nova Labs",
        "date":   "2026-12-21",
    })
    pdf, _ := doc.ExportPDF()
    _ = os.WriteFile("output.pdf", pdf, 0o644)
}`,
  },
  {
    id: "swift",
    label: "Swift",
    installCmd: "swift package add-dependency https://github.com/elliothux/wasmoffice-swift",
    language: "swift",
    code: `import Foundation
import Wasmoffice

let doc = try Docx.open("template.docx")
defer { doc.close() }
try doc.fillTemplate(["client": "Nova Labs", "date": "2026-12-21"])
let out = URL(fileURLWithPath: "output.pdf")
try doc.exportPDF().write(to: out)`,
  },
  {
    id: "java",
    label: "Java",
    installCmd: 'implementation("dev.wasmoffice:wasmoffice:1.0.0")',
    installPrefix: "gradle",
    language: "java",
    code: `import dev.wasmoffice.Docx;
import java.nio.file.*;
import java.util.Map;

try (var doc = Docx.open(Path.of("template.docx"))) {
    doc.fillTemplate(Map.of("client", "Nova Labs", "date", "2026-12-21"));
    Files.write(Path.of("output.pdf"), doc.exportPdf());
}`,
  },
  {
    id: "csharp",
    label: "C#",
    installCmd: "dotnet add package Wasmoffice",
    language: "csharp",
    code: `using Wasmoffice;

using var doc = Docx.Open("template.docx");
doc.FillTemplate(new Dictionary<string, object> {
    ["client"] = "Nova Labs",
    ["date"] = "2026-12-21",
});
await File.WriteAllBytesAsync("output.pdf", doc.ExportPdf());`,
  },
  {
    id: "dart",
    label: "Dart",
    installCmd: "dart pub add wasmoffice",
    language: "dart",
    code: `import 'dart:io';
import 'package:wasmoffice/wasmoffice.dart';

Future<void> main() async {
  final doc = await Docx.open('template.docx');
  await doc.fillTemplate({'client': 'Nova Labs', 'date': '2026-12-21'});
  await File('output.pdf').writeAsBytes(await doc.exportPdf());
  await doc.close();
}`,
  },
  {
    id: "ruby",
    label: "Ruby",
    installCmd: "gem install wasmoffice",
    language: "ruby",
    code: `require "wasmoffice"

Wasmoffice::Docx.open("template.docx") do |doc|
  doc.fill_template(client: "Nova Labs", date: "2026-12-21")
  File.binwrite("output.pdf", doc.export_pdf)
end`,
  },
  {
    id: "elixir",
    label: "Elixir",
    installCmd: '{:wasmoffice, "~> 1.0"}',
    installPrefix: "mix.exs",
    language: "elixir",
    code: `alias Wasmoffice.Docx

{:ok, pdf} =
  Docx.open!("template.docx")
  |> Docx.fill_template(%{client: "Nova Labs", date: "2026-12-21"})
  |> Docx.export_pdf()

File.write!("output.pdf", pdf)`,
  },
  {
    id: "cli",
    label: "CLI",
    installCmd: "brew install wasmoffice",
    language: "bash",
    code: `# Fill template and export PDF
wasmoffice fill template.docx \\
  --data '{"client":"Nova Labs"}' \\
  -o filled.docx
wasmoffice convert filled.docx -o output.pdf

# Render page to high-DPI PNG
wasmoffice render output.pdf --page 1 --scale 2 -o cover.png`,
  },
];
