# P31 分页复用、视口资源与交互

长文档连续编辑、跨页回访和命中保持一致。

状态为 `implemented`（工作树已验证，尚未发布至 npm；`sdk-release.json` 仍为 `0.0.2` / ABI `19`）。功能优先级 P1。依赖 [R3](r3-retained-scene-and-quality-gates.md)、[P15](p15-streaming-runtime-and-recovery.md)、[P23](p23-web-commands-and-react.md)。对应 [#3](https://github.com/elliothux/wasmoffice/issues/3)、[#5](https://github.com/elliothux/wasmoffice/issues/5)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 已实现范围

- **分页索引与增量复用（P31.1–P31.2）**：复用 [pagination-body.mbt](../../modules/layout/src/pagination-body.mbt) 的公共前后缀、位置收敛和尾部复用；在 `modules/layout` 增加可复用块统计与 `Layout::page_geometry_index`。
- **视口字节预算与固定策略（P31.3）**：在 `packages/web-core/src/viewport-resource-budget.ts` 提供有界缓存、`pin`/淘汰、换页取消预取与可诊断重试；接入 PPTX（共享母版/活动媒体固定）与 PDF（活动页/未保存对象固定）。
- **页面几何索引与局部拖动预览（P31.4）**：
  - MoonBit 侧提供 `docxPageGeometryIndex`、`xlsxPageGeometryIndex`、`pptxPageGeometryIndex`、`pdfPageGeometryIndex`（见 [pdf-p31-p35.mbt](../../modules/bridge/src/pdf/pdf-p31-p35.mbt)、[xlsx-p31-p35.mbt](../../modules/bridge/src/xlsx/xlsx-p31-p35.mbt)、[diff-candidate.mbt](../../modules/formats/src/xlsx/diff-candidate.mbt)）。
  - Web 侧在 [page-geometry-index.ts](../../packages/web-core/src/page-geometry-index.ts) 实现 `PageGeometryIndexCache` 与 `LocalDragPreview`，按 `{ documentId, revision, layoutId, page }` 绑定缓存，统一支持旋转逆矩阵命中、水平/竖排文本光标、BiDi 字素中点吸附与 `"after"`/`"before"` 亲和性，以及合并单元格 0 基坐标查询。
  - 在 [spreadsheet-editor.ts](../../packages/xlsx/src/web/spreadsheet-editor.ts)、DOCX/PPTX/PDF 指针控制器接入索引拉取与单次释放提交。XLSX 拉取不传打印 `layoutId`，由核心解析到当前 `grid.id`。
  - 修复 PDF 旋转页文本行（[pdf-p31-p35.mbt](../../modules/bridge/src/pdf/pdf-p31-p35.mbt)）：按 `displayMatrix` 变换 8 坐标字形 quad，输出 `vertical` 矩阵、`displayStartUtf16`/`displayEndUtf16` 与每字形首尾双光标停靠点。
  - 修复 `Milky2018/moon_skrifa@0.2.0` 调试日志：通过 [skrifa-patches](../../tools/skrifa-patches/index.json) 移除 `outline/tt_hint_engine.mbt` 的 `println`，保持五份 `.wasm` 零非标准宿主导入。

## 验证结果（2026-12-23）

环境：`Linux 6.18.65 x86_64`、Node `v26.15.1`、Bun `1.5.0`、Playwright `1.63.0` Chromium。

- **DOCX 分页基准**（`test-lab/`：`moon run tools/p17-docx-perf.mbtx -- ../.temp/p31/baseline-docx.wasm ../packages/wasm/dist/docx.wasm`，全部场景通过）：
  - `p31-500-page` / `page-3`：`localConvergence: true`，`reusedPages: 498`，`reflowedPages: 2`，`comparedBlocks: 30`，`translatedPositions: 1`，p50 `2.89 ms`（基线 `2.63 ms`），冷排 `149.0 ms`（基线 `146.1 ms`）。
  - `p31-500-page` / `middle`：`localConvergence: true`，`reusedPages: 498`，`reflowedPages: 2`，`comparedBlocks: 21`，`translatedPositions: 1`，p50 `2.81 ms`（基线 `2.69 ms`），冷排 `140.6 ms`（基线 `144.0 ms`）。
  - `p31-500-page` / `end`：`localConvergence: true`，`reusedPages: 498`，`reflowedPages: 2`，`comparedBlocks: 20`，`translatedPositions: 0`，p50 `2.76 ms`（基线 `2.72 ms`），冷排 `144.1 ms`（基线 `146.3 ms`）。
  - 必要传播场景：`p31-footnote-propagation`（`3 -> 5` 页，`reflowedPages: 5`）、`p31-evenodd-propagation`（`5 -> 8` 页，`reflowedPages: 8`）、`p31-floating-table-propagation`（`4 -> 5` 页，`reflowedPages: 5`）。
- **浏览器用例（Chromium）**：
  - `p31-viewport-interaction.spec.ts`（5/5）：PPTX/PDF 媒体回访预算与固定、PPTX 旋转对象命中与单次 `commitPptxDrag`、PDF 旋转页对象/竖排文本命中与单次 `movePdfObject`、XLSX 合并单元格 0 基坐标与单次 `drawingGestureXlsx` 提交。
  - `docx-p17-layout.spec.ts`（11/11，含 P31 合并单元格/连字/CJK 组合/RTL/缩放一致性）。
  - `p15-2-stream.spec.ts`（5/5，含 P31 媒体回访与字节一致）。
- **构建与探针**：`bun run check`、`bun run build`、`bun run pack:sdk` 通过；`p16-core.test.ts`（5/5）验证无浏览器导入与基础引擎往返。

## 边界与未验证项

- 仅覆盖 Chrome/Chromium 验收；120 Hz / 8.3 ms 帧预算与 WebView2/Safari/WKWebView 未作支持声明。
- 本次未运行 PPTX 200 页、PDF 300 页独立基准脚本；P31.3 由 Chromium 媒体回访预算用例覆盖。
- 尚未执行 `git commit`、`git push` 或 npm 新版本发布。
