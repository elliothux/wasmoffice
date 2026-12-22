---
title: 兼容性矩阵与限制
description: 浏览器内核要求、运行时支持范围、单格式体积预算与当前明确边界。
---

## 运行环境支持

| 宿主环境 | 当前状态 | 说明 |
| --- | --- | --- |
| Chrome / Chromium（WasmGC + OffscreenCanvas） | **已支持** | 唯一验收与适配的浏览器内核 |
| Node.js 26（ESM） | **已支持** | 与浏览器共享同一份 WasmGC 引擎 |
| Bun、WebView2、Safari、WKWebView | P29 计划验证 | 尚无对应宿主的支持结论 |
| Firefox | 暂不在范围内 | 未维护测试矩阵 |
| 独立 CLI（native） | 规划中（P37） | 尚未发布 |
| Go / Rust / Python / Swift 绑定 | 规划中（P44） | 基于同一 MoonBit 核心 + native C ABI |

## 构建与协议约束

- **单格式 Wasm 上限**：每个 `<format>.wasm` 经 `moon-wasm-opt -Oz` 优化后硬上限为 `16 MiB`（16,777,216 B）。
- **协议覆盖**：418 项操作（355 公开 + 63 内部），全部 `typedRequest: true`。
- **ABI 版本**：当前为 **ABI 19**（使用 `js-string` 与 64 KiB 线性内存暂存区分块传字节）。
- **本地化**：默认编辑器 UI 当前内置 `zh-CN` 与 `en-US`；网站与示例支持五种语言（`en` / `zh` / `ja` / `ko` / `es`），文档支持中英文（其余语言自动回退至英文）。

## 明确暂不包含的能力

- VBA 宏执行、完整历史二进制格式（`.doc` / `.xls` / `.ppt`）。
- OCR（P40）、PDF 数字证书验签与签名（P41）、审阅式 AI 编辑（P36）、多人协同合并（P46 / P47）。
