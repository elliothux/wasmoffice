---
title: Node.js SDK
description: 使用 @wasmoffice/node 在 Node.js >=24 中零外部依赖处理 DOCX、XLSX、PPTX 与 PDF。
---

`@wasmoffice/node` 提供 Node.js >=24 ESM 命名导出：`Docx`、`Xlsx`、`Pptx`、`Pdf`，底层通过有界的 `node:worker_threads` 池运行与浏览器相同的 WasmGC 引擎。

**无需安装 Puppeteer、Playwright、Chromium 或 LibreOffice。**

## 常用高层操作

```ts
import { Docx, Pdf, Pptx, Xlsx } from "@wasmoffice/node";

// DOCX: fill template, export PDF, and save
const doc = await Docx.create();
try {
  await doc.fillTemplate({ client: "Nova Labs", contractId: "WO-2026-0142" });
  const pdf = await doc.exportPdf();
  console.log("PDF bytes:", pdf.byteLength);
  await doc.save("./out/contract.docx", { overwrite: true });
} finally {
  await doc.close();
}

// XLSX: write values and formulas, then recalculate
const book = await Xlsx.create();
try {
  const [{ id: sheet }] = await book.sheets();
  await book.setCell(sheet!, "A1", 1200);
  await book.setCell(sheet!, "A2", 3400);
  await book.setFormula(sheet!, "A3", "=SUM(A1:A2)");
  await book.recalculate();
  console.log((await book.getCell(sheet!, "A3")).display);
} finally {
  await book.close();
}
```

## 类型化底层 `execute()`

除了高层原子方法，所有会话都支持 `execute(command)` 直接调用与浏览器完全一致的类型化协议命令。完整可复制脚本见 [Node.js 批处理示例](/zh/examples/headless/node-batch/)。

`@wasmoffice/node` 还提供按需入口：外部格式导入器（P42）、宿主 OCR/校对/引文服务（P40）、PDF 签名检查与增量签署（P41）、XLSX UDF 宿主（P43）以及协作副本接口（`createCollaborationSeed`、`openCollaborationReplica`、`openCollaborativeDocument`）。详见 [实时协作 SDK](/zh/docs/sdks/collaboration/)。
