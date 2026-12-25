# P33 跨格式模板与批量生成

ERP 和自动化任务从一份模板批量生成合同、报表、演示稿与表单副本。

状态为 `implemented`（工作树已验证，尚未发布至 npm；`sdk-release.json` 仍为 `0.0.2` / ABI `19`）。功能优先级 P2。依赖 [P22](p22-node-sdk.md)、[P26](p26-unified-document-api.md)、[P28](p28-structured-extraction.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#4](https://github.com/elliothux/wasmoffice/issues/4)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 已实现范围

- **公共模板语法与安全求值（P33.1）**：在 `modules/formats` 与协议层编译不可变计划，支持 `{{field}}`、`{{#if}}…{{else}}…{{/if}}`、`{{#each}}…{{/each}}`、`{{@image key}}`、字面转义与格式化白名单；拒绝原型路径、动态索引、函数调用、访问器与循环引用，提供带位置的诊断。保留现有 `Docx.fillTemplate`（256 项限制、单次撤销、重复键拒绝）。
- **四格式原生生成（P33.2）**：
  - **DOCX**（`modules/formats/src/docx/template-generate.mbt`）：跨 run 样式继承、段落条件、表格行循环与具名 PNG/JPEG 替换；图片关系写入相对 `Target="media/..."`。
  - **XLSX**：保留数值/布尔/日期类型与 `=1+1` 字面文本，循环复制行并平移相对公式（保留 `$B$3`、样式、合并与重算）。
  - **PPTX**（[template-generate.mbt](../../modules/formats/src/pptx/template-generate.mbt)）：文本框替换、按 `bindings` 复制幻灯片、替换具名图片与备注关系；修复共享 `notesSlide` 误删问题，当未循环页仍引用同一 `notesSlide` 时保留该部件并重指向其 `.rels` 中的反向 `slide` 关系。
  - **PDF**（[template-generate.mbt](../../modules/formats/src/pdf/template-generate.mbt)）：按 `bindings` 填写文本字段与复选框，更新 `/V`/`/AS`/`/AP`；`maxOutputBytes` 直接按最终序列化字节校验。
- **Node 并发批量生成（P33.3）**：在 [template.ts](../../packages/node/src/template.ts) 提供 `compileTemplate`、`generate` 与 `generateMany`；使用 `inFlight.size + completed.size < concurrency` 有界队列并在 `Promise.race` 后及时排水，支持 `stopOnError`、`AbortSignal`、按序输出、错误隔离与幂等 `close`。

## 验证结果（2026-12-23）

环境：`Linux 6.18.65 x86_64`、Node `v26.15.1`、Bun `1.5.0`、Playwright `1.63.0` Chromium。

- **MoonBit 测试**：`modules/formats/src/pptx`（297/297 通过，含共享 `notesSlide` 保留与反向关系重指向回归）。
- **Bun 集成测试**：`tests/integration/p33-template-automation.test.ts`（9/9 通过）：四格式真实原件 0/1/3 循环、`qpdf`/`pdfinfo`/`pdftotext` 表单核验、重复运行确定性、旧 `Docx.fillTemplate` 回归、安全诊断、边界上限 +1 拒绝、`generateMany` 并发 `<= 2` 与取消/释放。
- **浏览器用例（Chromium）**：`p24-cross-end-delivery.spec.ts`（7/7 通过，含 `compileTemplate` 生成的四格式产物在 React Chromium 干净渲染）。

## 边界与未验证项

- 不提供可视化模板设计器、任意脚本、跨文档事务或外部数据源连接器。
- PDF 仅支持已声明的表单字段填充，不支持正文流替换或页面循环。
- 尚未执行 `git commit`、`git push` 或 npm 新版本发布。
