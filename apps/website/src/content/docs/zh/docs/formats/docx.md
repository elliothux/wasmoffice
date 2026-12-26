---
title: DOCX 文字文档
description: DOCX 会话、文字与表格排版、CJK/IME 输入、模板填充、批注修订与同布局 PDF 导出。
---

`docx.wasm` 在 MoonBit 核心内持有文档权威状态、撤销重做历史、字体塑形与分页结果，浏览器仅负责绘制 `FlatSceneBuffer` 与采集原生输入法事件。

## 支持的核心能力

- **创建与打开**：支持 `blank: true` 新建空白文档、`Uint8Array` 打开、以及 HTTP `Range` 206 远程按需打开。
- **编辑与格式**：正文/表格单元格编辑、样式、主题、列表、超链接、页眉页脚、脚注尾注、分节与数学公式。
- **审阅与模板**：本地批注与修订记录、查找替换（`replaceAllText`）以及占位符模板填充（`fillTemplate`）。
- **保存与导出**：保真写回 `.docx` 并保留未修改 XML 与资源关系；支持同布局导出 PDF。

## 接入入口

- React：`@wasmoffice/react/docx`（`DocxEditor` / `mountEditor`）
- 无框架 Web：`@wasmoffice/docx/web`（`mountWebEditor`）
- 无头 Worker：`@wasmoffice/docx/headless`（`DocxWorkerSession`）
- Node.js：`@wasmoffice/node`（`Docx`）

体验实时编辑：[产品架构与性能白皮书](/zh/examples/docx/business-report/) · [服务协议模板与审阅](/zh/examples/docx/contract-review/)。

## 当前边界

- 旧版 `.doc` 二进制文件支持通过按需 `legacy-import.wasm`（P42）尽力导入；宏执行不在当前承诺范围内。
- 无法保留或暂未支持的 XML 特性会返回诊断信息，不静默丢弃内容。
- 校对/引文服务（P40）、自定义嵌入对象（P43）与实时协作（P49）均为按需启用，单用户会话保持隔离。
