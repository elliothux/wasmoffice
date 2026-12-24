# P34 原子批量编辑与宿主插件

组合编辑一次提交、撤销和恢复，接入受信任插件。

状态为 `implemented`（工作树已验证，尚未发布至 npm；`sdk-release.json` 仍为 `0.0.2` / ABI `19`）。功能优先级 P2。依赖 [P23](p23-web-commands-and-react.md)、[P21](p21-typed-command-protocol.md)。对应 [#2](https://github.com/elliothux/wasmoffice/issues/2)、[#5](https://github.com/elliothux/wasmoffice/issues/5)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 已实现范围

- **核心原子事务（P34.1）**：
  - 四格式提供 `executeBatchDocx`/`executeBatchXlsx`/`executeBatchPptx`/`executeBatchPdf`，支持隔离候选预演（`dryRun` + `candidateId`）、一次修订推进、单条历史记录、空效果不增历史、第二步失败整批回滚与 Worker 崩溃重放。DOCX 批次兼容规范字段 `"operation"` 与 `"op"`。
  - 修复四格式 `web-mount.ts`（[docx](../../packages/docx/src/web/web-mount.ts)、[xlsx](../../packages/xlsx/src/web/web-mount.ts)、[pptx](../../packages/pptx/src/web/web-mount.ts)、[pdf](../../packages/pdf/src/web/web-mount.ts)）：在 `transaction`/`commitPreview` 返回 `committed && changed` 后调用 `editor.resume()` / `editor.refresh()` 同步编辑器状态与修订，避免后续 `save()` 误报 `revision-conflict`。
- **三层插件体系（P34.2）**：
  - `CorePlugin`（无 DOM）：在 [plugins.ts](../../packages/web-core/src/plugins.ts) 与 Node [pool.ts](../../packages/node/src/pool.ts)/[pool-helpers.ts](../../packages/node/src/pool-helpers.ts) 接入 `beforeCommand`、`beforeSave`（候选副本隔离）与 `onCommit`（异常隔离、仅在 `changed` 后触发且重放期禁用）。`isReadOnlyCommandOperation` 新增 `NON_COMMITTING_OP_PATTERN`，过滤 `open*`、空白 `create*`、`importDocxMarkup`/`importXlsxDelimited`、`close*`、`cancel*Range`/`Stream`、`hit*`、`caret*`、`flow`、模板编译/生成、`diff*` 与 `*PageGeometryIndex`。
  - `WebHostPlugin`：接入命令、菜单、快捷键、粘贴拒绝/改写（改写返回 `{ action: "allow", data }`）、实例隔离 DOM 覆盖层、IME 抑制与 `verifyTarget` 过期检查。
  - `ReactEditorPlugin`（[plugin-host.tsx](../../packages/ui/src/plugin-host.tsx)、[plugin-runtime.ts](../../packages/ui/src/plugin-runtime.ts)）：面板、Ribbon 控件与画布覆盖层通过 Portal 渲染进实例 ShadowRoot；关闭面板恢复焦点；[controller-output.ts](../../packages/ui/src/controller-output.ts) 将原始 `rawOutput` 作为 `receipt` 传入 `markSaved`/`markDownloaded`，保证 `beforeSave` 改写字节时不破坏 `EditorOutput` WeakSet 身份。

## 验证结果（2026-12-23）

环境：`Linux 6.18.65 x86_64`、Node `v26.15.1`、Bun `1.5.0`、Playwright `1.63.0` Chromium。

- **MoonBit 测试**：`modules/formats/src/xlsx`（297/297）、`modules/formats/src/pptx`（297/297）。
- **Bun 集成测试**：`tests/integration/p34-batches-plugins.test.ts`（8/8 通过）：四格式原子批与失败回滚、禁止嵌套/越权改写/重入、`previewTransaction`/`commitPreview` 候选校验、`CorePlugin` 顺序/保存保护/异常隔离/LIFO 回滚。
- **浏览器用例（Chromium）**：
  - `p34-plugins.spec.ts`（2/2）：同一核心插件跨 headless 与 web-core 隔离运行、IME 抑制、粘贴拒绝/改写、过期 `verifyTarget`；React ShadowRoot Portal、焦点恢复、重复 ID/快捷键冲突拒绝、卸载重装与 `beforeSave` 失败保护及重试成功。
  - `wasmoffice-p15-4-crash-replay.spec.ts`（13/13）与 `wasmoffice-p15-4-checkpoint.spec.ts`（6/6）：三处终止 Worker 恢复、检查点确认、幂等重开与重放期零插件副作用。

## 边界与未验证项

- 插件运行在宿主显式装载的受信任代码范围，不提供脚本沙箱。
- 异步自定义函数与嵌入对象归 [P43](../p43-functions-and-objects.md)；多端事务同步归 [P46](../p46-transaction-sync.md)。
- 尚未执行 `git commit`、`git push` 或 npm 新版本发布。
