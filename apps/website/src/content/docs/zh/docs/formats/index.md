---
title: 格式能力总览
description: wasmoffice 四类文档格式（DOCX、XLSX、PPTX、PDF）的读取、渲染、编辑、保存与转换概览。
---

wasmoffice 按格式拆分为四个独立引擎与包入口，共享同一套 MoonBit 基础库（ZIP/OPC、XML、字体塑形、分页与通用绘制）。读取、展示、编辑、无损写回与转换分别声明范围，不混用兼容性承诺。

| 格式 | 独立引擎 | 核心能力 | 导出与转换 | 在线示例 |
| --- | --- | --- | --- | --- |
| **DOCX** | `docx.wasm` | 段落/表格排版、CJK/IME、批注修订、校对/引文、公式、模板填充 | DOCX 保存、同布局 PDF | [查看示例](/zh/examples/docx/business-report/) |
| **XLSX** | `xlsx.wasm` | 网格编辑、公式重算、批量 UDF、动态数组、透视表、条件格式 | XLSX 保存、基础打印 / PDF | [查看示例](/zh/examples/xlsx/financial-model/) |
| **PPTX** | `pptx.wasm` | 主题母版继承、复合图形、文本框、自定义对象、表格图表、放映 | PPTX 保存、静态 PDF | [查看示例](/zh/examples/pptx/product-pitch/) |
| **PDF** | `pdf.wasm` | 源坐标渲染、全文检索、OCR 图层、签名、页面整理、批注表单、真实脱敏 | PDF 保存、文本型 PDF → Office | [查看示例](/zh/examples/pdf/architecture-brief/) |

## 按需导入器与实时协作

- **23 种外部导入格式（P42）**：5 个独立 `*-import.wasm` 模块（`odf`、`xml-packages`、`publication`、`legacy`、`iwork`）仅在打开匹配外部文件时按需加载。
- **实时协作（P46–P52）**：可选 `@wasmoffice/collaboration` 与 `collaboration.wasm` 支持 XLSX、DOCX、PPTX 及受限 PDF 批注/表单协作；单用户会话不会拉取 `collaboration.wasm`。

## 查阅各格式指南

- [DOCX 文字文档](/zh/docs/formats/docx/)
- [XLSX 电子表格](/zh/docs/formats/xlsx/)
- [PPTX 演示文稿](/zh/docs/formats/pptx/)
- [PDF 文档](/zh/docs/formats/pdf/)

完整文件级兼容证据与限制请查阅 [兼容性矩阵与限制](/zh/docs/reference/compatibility/)。
