# P35 文档比较与差异定位

对照两份 DOCX 并跳转到具体差异。

状态为 `implemented`（工作树已验证，尚未发布至 npm；`sdk-release.json` 仍为 `0.0.2` / ABI `19`）。功能优先级 P2。依赖 [P17](p17-docx-layout-cjk-and-controls.md)、[P21](p21-typed-command-protocol.md)、[P28](p28-structured-extraction.md)、[P34](p34-atomic-batches-and-plugins.md)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 已实现范围

- **对齐与细化（P35.1–P35.2）**：在 `modules/formats/src/docx/diff-align.mbt` 及协议层实现只读比较会话，按故事区/块/表格行列对齐，稳定处理重复段落，按字素边界返回 UTF-16 范围，区分内容增删、表格插行/单元格修改与纯格式变化，忽略纯 run 拆分。固定修订显示视图（`allMarkup`/`original` 正确包含删除内容）。
- **只读比较面板与导航（P35.3）**：在 [document-diff.ts](../../packages/docx/src/web/document-diff.ts)、[document-diff-helpers.ts](../../packages/docx/src/web/document-diff-helpers.ts)、[docx-diff-panel.tsx](../../packages/react/src/docx/docx-diff-panel.tsx) 与 [docx-diff-overlay.ts](../../packages/react/src/docx/docx-diff-overlay.ts) 实现分页拉取、键盘跨页前后跳转、高亮叠加层、缩放后按语义锚点重算几何、左文档编辑使旧 diff 失效、关闭恢复焦点与损坏/取消/截断防误报“无差异”。
- **XLSX/PPTX 候选差异（P35.4）**：在 [diff-candidate.mbt](../../modules/formats/src/xlsx/diff-candidate.mbt) 与 PPTX diff 实现同源候选比较：XLSX 检测同值公式变化与重算受影响单元格（支持静态与事务候选），PPTX 在 `sameOrigin: true` 时按对象身份配对移动形状、在 `false` 时分离为删除/新增。

## 验证结果（2026-12-23）

环境：`Linux 6.18.65 x86_64`、Node `v26.15.1`、Bun `1.5.0`、Playwright `1.63.0` Chromium。

- **Bun 集成测试**：`tests/integration/p35-document-diff.test.ts`（10/10 通过）：段落增删、重复段稳定顺序、表格插行与单元格编辑、仅格式变化与纯 run 拆分零差异、组合字符/代理对/BiDi UTF-16 范围、五种 `reviewView` 投影、分页与幂等关闭、严格零写入、XLSX 同值公式与重算差异、PPTX `sameOrigin` 移动配对、过期/取消/损坏/超预算保护。
- **浏览器用例（Chromium）**：
  - `p35-document-diff.spec.ts`（4/4）：编辑模式跨页键盘导航/缩放重查/零写入/焦点恢复、只读视图模式 Compare、左文档编辑失效旧结果、损坏文件/取消/截断不误报“无差异”。
  - `docx-tracking.spec.ts`（2/2）：含修订跟踪文档的固定审阅视图零写入比较。

## 边界与未验证项

- 仅比较结构与语义内容，不将纯分页变化当成正文差异；未匹配的移动先标记为删除与新增。
- AI 审计建议与审批流程归 [P36](p36-reviewable-ai-edits.md)。
- 尚未执行 `git commit`、`git push` 或 npm 新版本发布。
