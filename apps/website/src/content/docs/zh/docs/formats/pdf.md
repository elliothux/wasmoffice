---
title: PDF 文档
description: PDF 源对象图读取、全文检索、页面整理、批注表单、真实脱敏与 PDF 转 Office。
---

`pdf.wasm` 直接解析 PDF 源对象图并保留原始坐标与文字映射，在原对象图上做局部事务修改与保存，而不是将页面重绘为图片后再拼回 PDF。

## 支持的核心能力

- **阅读与检索**：源坐标分页渲染、页内文字选择、文本提取（`extractText`）与关键词检索（`search`）。
- **页面整理**：页面旋转、重排、删除与插入空白页；大文件支持经源完整性校验的页旋转与分块保存。
- **批注与表单**：便笺、高亮、文本字段与复选框；内联字段与属性面板共享同一个草稿候选值。
- **真实脱敏（Redaction）**：通过独立清理输出路径彻底移除底层内容，而非仅覆盖黑色矩形。
- **反向转换**：文本型 PDF 支持转换为 DOCX / XLSX / PPTX。

## 接入入口

- React：`@wasmoffice/react/pdf`（`PdfEditor` / `mountEditor`）
- 无框架 Web：`@wasmoffice/pdf/web`（含独立阅读器 `PdfViewer.create`）
- 无头 Worker：`@wasmoffice/pdf/headless`（`PdfWorkerSession`）
- Node.js：`@wasmoffice/node`（`Pdf`）

体验示例：[架构简报 PDF](/zh/examples/pdf/architecture-brief/) · [安全发布与脱敏核查单](/zh/examples/pdf/release-checklist/)。

## 当前边界

- 宿主注入 OCR 文字层与可搜索 PDF 副本导出（P40）、签名检查与增量签署副本（P41）以及受限批注/表单协作（P50）均已实现。
- 内置远程 OCR/KMS/OCSP 服务不在范围内，由宿主提供提供方、签名器与验签器。共享协作会话期间默认禁止正文编辑、换页/旋转、签署与脱敏。
