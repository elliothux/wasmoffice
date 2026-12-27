# @wasmoffice/dsh-wasmoffice

面向 DeepSeek Harness（DSH）的本地优先 Office 套件插件：在右侧栏标准化标签页内打开、预览、编辑并写回 **DOCX、XLSX、PPTX 与 PDF** 文档，并实时呈现 Agent 的修改进度。

## 支持格式

- **DOCX**：富文本、表格、批注与修订。
- **XLSX**：电子表格、公式计算与图表。
- **PPTX**：幻灯片实时草稿预览、编辑与可视化素材。
- **PDF**：阅读、批注、表单与脱敏。

## 核心特性

- **右侧栏预览与编辑**：在标准化 DSH 标签页中按格式图标展示文档，支持预览/编辑一键切换并原子写回工作区。
- **Agent 工具与技能**：提供结构化文档工具与延迟披露技能（`office`、`office-docx`、`office-xlsx`、`office-pptx`、`wasmoffice-slides`），复用 `@wasmoffice/agent-core` 与 `@wasmoffice/agent-mcp`。
- **零外部转码依赖**：基于 WasmOffice 本地 MoonBit / WasmGC 引擎运行，无需无头浏览器或远程转换服务。

## 相关链接

- [WasmOffice 文档](https://wasmoffice.dev/)
- [源码仓库](https://github.com/elliothux/wasmoffice)
