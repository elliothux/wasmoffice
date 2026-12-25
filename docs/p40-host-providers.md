# P40 OCR、校对与引文服务

让扫描页可搜索，按建议修订正文和插入引文。

状态为 `implemented`（工作树已验证，未发布）。功能优先级 P2。依赖 [P18](implemented/p18-pdf-rendering-editing-and-conversion.md)、[P34](implemented/p34-atomic-batches-and-plugins.md)、[P28](implemented/p28-structured-extraction.md)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与范围

宿主分别注入 `OcrProvider`、`ProofingProvider`、`CitationProvider`。校对和 OCR 结果复用 P28 版本化位置，修订变化后拒绝回填。首批支持扫描 PDF、DOCX 正文校对和引文插入。复用 [PDF 文本选择](../modules/formats/src/pdf/input-text-selection.mbt)、[DOCX 修订](../modules/formats/src/docx/revisions.mbt)及 [P34](implemented/p34-atomic-batches-and-plugins.md) 的事务。凭据、账号和远程服务由宿主管理。

### 实现归属

Provider 生命周期和取消归 web-core。PDF 核心负责文字映射、[文字输出](../modules/formats/src/pdf/input-text-output.mbt)和[脱敏](../modules/formats/src/pdf/input-redaction.mbt)。DOCX 核心维护修订、引文域与书目源。界面只展示候选及调用公开命令。

## 实施批次

1. **P40.1 请求生命周期**。每次只发送明确选中的页或文本范围。绑定文档、修订、请求号、语言、页或段落身份和取消信号。限制页数、像素、字数、并发、超时和结果大小。远程处理前说明范围并取得宿主授权。关闭、换文档、选区变化取消过期工作。
2. **P40.2 OCR**。先用本地模拟结果描述文字、阅读顺序、置信度与四边形。核心逆变换旋转、裁剪与缩放，拒绝非有限或越界坐标。消除与已有文本层重复的结果。会话层支持搜索、复制和转 DOCX。用户显式选择写入时才生成可搜索的 PDF 副本。保留原图片、视觉几何及签名保护。脱敏输出须同时清除有关文字层。
3. **P40.3 校对**。核心将请求片段位置映射到当前 UTF-16 范围，检查字素边界和原文。界面提供键盘定位、忽略、替换和撤销。对重叠建议去重或要求逐项选择，拒绝对受保护控件的写入。
4. **P40.4 引文**。查询只返回受限书目字段、来源 ID 与显示文本。用户预览后复用[现有引文域](../modules/formats/src/docx/bibliography-citation.mbt)与[书目源编辑](../modules/formats/src/docx/bibliography-source-edit.mbt)插入引文及书目条目。稳定 ID 防止重复插入。无法生成可更新域时明确提示静态文本。Zotero 等适配放在宿主。

## 验收标准

- 同一 PDF 包含扫描页、旋转裁剪页与已有文字页。模拟 OCR 后分别搜索、复制和转 DOCX，核对顺序、位置和无重复。另存后用 qpdf、Poppler 检查结构、文本和原图。验证脱敏后目标文字不可提取。
- 用含组合字符、中文、受保护控件的 DOCX 检查建议定位、替换、撤销、引文去重与保存重开。独立核对正文与字段。
- 无服务、请求取消、非法坐标、迟到响应或服务失败时原稿与历史不变。检查实际请求中无未选页面、整篇正文或密钥。按风险扩展私有 `p13-outputs.spec.ts`、`p13-redaction.spec.ts` 和 `docx-p17-controls.spec.ts`（注：仓库内实际文件为 `p13-outputs.spec.ts`，无 `p13-conversions.spec.ts`）。

## 交付与验证记录

- 实现模块：`modules/formats/src/pdf/{input-ocr,input-ocr-write}.mbt`、`modules/formats/src/docx/{proofing-ops,citation-provider}.mbt`、`modules/protocol/src/{pdf,docx}/*-p40.mbt`、`modules/bridge/src/{pdf/pdf-p40,docx/docx-p40}.mbt`；TS 层位于 `packages/web-core/src/{provider-types,providers}.ts`、`packages/docx/src/web/proofing-citation.ts`、`packages/pdf/src/web/ocr-signatures.ts`、`packages/node/src/providers.ts` 及 `packages/react/src/{docx,pdf}/*`。
- 公开操作（7 项）：`applyPdfOcrLayer`、`clearPdfOcrLayer`、`exportSearchablePdf`、`prepareDocxProofingScope`、`validateDocxProofingSuggestions`、`applyDocxProofingSuggestion`、`insertDocxProviderCitation`。
- 验证结果（工具：`moon 0.1.20261218`、`bun 1.5.0`、`qpdf 11.9.0`、`poppler 24.02.0`、`Chromium 153.0.8010.12`）：
  - MoonBit 单测：`wasmoffice/formats/pdf` 43/43、`wasmoffice/formats/pdf-convert` 1/1、`wasmoffice/formats/docx` 35/35 通过。
  - 集成测试：`test-lab/tests/integration/p40-host-providers.test.ts` 5/5 通过（94 断言），核对 `qpdf --check`、`pdftotext`、脱敏清除 OCR 文本、受保护控件拒绝及引文 `sourceId` 去重。
  - 浏览器 E2E：`p40-host-providers.spec.ts` 3/3、`docx-p17-controls.spec.ts` 11/11、`p13-outputs.spec.ts` 3/3、`p13-redaction.spec.ts` 5/5 通过。
- 已修复问题：`packages/docx/src/web/editor.ts` 调整 `proofingCitation` 初始化至 `observable` 之后；`packages/pdf/src/web/ocr-signatures.ts` 与 `packages/node/src/providers.ts` 改为跨页累加 `totalItems`；`configure()` 克隆状态快照以触发 React `useSyncExternalStore` 更新。
- Wasm 体积（`moon-wasm-opt -Oz`，0 自定义宿主导入）：`docx.wasm` 5,454,544 B（5.20 MiB）、`pdf.wasm` 8,988,653 B（8.57 MiB）。
- 未覆盖范围：未接入真实远程 OCR、校对或 Zotero 服务，均由本地模拟宿主验证。
