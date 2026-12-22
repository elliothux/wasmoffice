# P25 XLSX 大表回访、局部编辑与流式保存

编辑首屏单元格，回访远行，安全保存并恢复。

状态为 `implemented`。功能优先级 P1。依赖 [P15](p15-streaming-runtime-and-recovery.md)、[P16](p16-xlsx-calculation-and-data-parity.md)。对应 [#5](https://github.com/elliothux/wasmoffice/issues/5)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 已交付范围

- **P25.1 远行读取恢复点与峰值计量**：核心在 [`seek-inflate.mbt`](../../modules/core/src/archive/seek-inflate.mbt)、[`entry-stream.mbt`](../../modules/core/src/archive/entry-stream.mbt)、[`stream.mbt`](../../modules/core/src/archive/stream.mbt)、[`reader-metrics.mbt`](../../modules/core/src/archive/reader-metrics.mbt)、[`row-index.mbt`](../../modules/formats/src/xlsx/row-index.mbt) 与 [`row-blocks.mbt`](../../modules/formats/src/xlsx/row-blocks.mbt) 将行号到 XML 原始偏移的索引与 Deflate 解压恢复点分离。存储条目按偏移随机读取。Deflate 每约 4096 行或 1 MiB 解压量在块边界记录位偏移、解压偏移、最多 32 KiB 滑动字典与校验进度（字典预算 2 MiB，行块缓存预算 1 MiB），参考 [zlib zran.c](https://github.com/madler/zlib/blob/v1.3.1/examples/zran.c)。跨块长行从行首前的恢复点解码。局部命中不替代整条目 CRC 校验。
- **P25.2 分块合并流式写回**：在 [`sheet-merge-stream.mbt`](../../modules/formats/src/xlsx/sheet-merge-stream.mbt)、[`sheet-merge-xml.mbt`](../../modules/formats/src/xlsx/sheet-merge-xml.mbt)、[`save-stream.mbt`](../../modules/formats/src/xlsx/save-stream.mbt) 与 [`package.mbt`](../../modules/core/src/archive/package.mbt) 复用 `StreamWriter`（单块输出缓冲上限 256 KiB）按行列顺序流式合并源 XML 与稀疏修改，保留未改片段、行属性、命名空间、扩展、关系与未改压缩媒体。重写条目按实际输出更新 CRC、长度、目录与 ZIP32/ZIP64 偏移，仅在最终 `validated` 且宿主写入成功后推进保存屏障。
- **P25.3 稀疏局部编辑、依赖审计、计算与历史**：在 [`sparse-edits.mbt`](../../modules/formats/src/xlsx/sparse-edits.mbt)、[`sparse-audit.mbt`](../../modules/formats/src/xlsx/sparse-audit.mbt)、[`sparse-calc.mbt`](../../modules/formats/src/xlsx/sparse-calc.mbt)、[`sparse-agg.mbt`](../../modules/formats/src/xlsx/sparse-agg.mbt)、[`sparse-transaction.mbt`](../../modules/formats/src/xlsx/sparse-transaction.mbt)、[`sparse-viewport.mbt`](../../modules/formats/src/xlsx/sparse-viewport.mbt) 与 [`formula-dependency-index.mbt`](../../modules/formats/src/xlsx/formula-dependency-index.mbt) 由工作表持有按坐标排序的稀疏覆盖集。查询、视口、复制、纯文本粘贴（`Session::paste`）、计算与保存共用合并读取入口。编辑前先完成工作簿与表保护、合并锚点、验证、结构化表与公式依赖的有界审计（含跨表与整列聚合，聚合缓存上限 4 MiB），接入原事务与撤销/重做（单条物化历史检查上限 4 MiB 并按 FIFO 控制总预算），同步恢复非驻留行高、隐藏、`zeroHeight` 与隐藏行感知键盘导航。
- **P25.4 保存、HTTP 区间与崩溃恢复联调**：复用 [`range-session.ts`](../../packages/wasm/src/range-session.ts)、[`xlsx-session.ts`](../../packages/xlsx/src/core/xlsx-session.ts)、[`spreadsheet-output.ts`](../../packages/xlsx/src/web/spreadsheet-output.ts)、[`file.ts`](../../packages/xlsx/src/worker/file.ts) 与 [`save-stream.ts`](../../packages/web-core/src/save-stream.ts)，打通本地文件与固定版本 HTTP 区间源，支持中途取消、源版本变化检测、已确认事务日志与崩溃重放恢复。

## 持久边界与回退规则

- **预算上限**：行块缓存 1 MiB、Deflate 恢复点字典 2 MiB（每点至多 32 KiB）、流式输出缓冲 256 KiB、稀疏聚合缓存 `agg_cache` 4 MiB、单条物化历史检查 4 MiB。
- **支持与回退**：稀疏局部编辑覆盖区间打开工作表上单格及矩形区域的数值、文本、空白写入、清除与纯文本粘贴。结构性编辑、结构化剪贴板粘贴（`paste_cells` / `paste_drawing`）、动态数组/溢出、外部引用、易失或未支持公式，以及 `agg_cache > 4 MiB` 时，通过粘性 `materialize_fallback` 回退完整物化（受 128 MiB / 100,000 单元格上限约束）或明确拒绝。
- **验收边界**：浏览器验收仅覆盖 Chrome/Chromium；未执行其他浏览器引擎及全仓库完整测试套件。

## 已验证结果

验证日期 2026-12-22，根提交 `2f414ca9`，私有 `test-lab` 提交 `628e10c`，环境 Chrome/Chromium：

- 核心与静态检查：`moon -C modules/core test --target wasm-gc`（160/160，0 warnings）、`moon -C modules/formats test --target wasm-gc src/xlsx`（82/82，0 warnings）、根目录 `bun run format && bun run build && bun run check`（`xlsx.wasm` 4.4 MiB）、`test-lab/` 的 `format:check`、`check:lines`、`typecheck`、`lint` 全部通过。
- 定向浏览器验收：在 `test-lab/` 执行 `WASMOFFICE_PW_SHARD_MODE=1 bunx playwright test tests/browser/p15-2-stream.spec.ts tests/browser/p15-http-range.spec.ts tests/browser/wasmoffice-p15-4-checkpoint.spec.ts tests/browser/wasmoffice-p15-4-crash-replay.spec.ts`，27/27 通过（`sourceUnchanged: true`）。其中 4 项 P25 专项覆盖 5 万/10 万行 Deflate 与 Stored 远行回访、100,001 格纯文本粘贴与 `=A2*3` 撤销重做、跨表与整列依赖、超过 300 KiB 跨块长行与稀疏行号、表保护与坏 CRC 拒绝、HTTP 固定版本与保存中途取消、检查点及崩溃重放。

| 场景 | `scanBytes` | `residentBytes` | `peakRowBlockBytes` | `peakDictionaryBytes` | `peakInflateBufferBytes` | `peakOutputBufferBytes` | `rereadInflatedBytes` | `recoveryHits` | `materializedSheet` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 50K 样本 | 2,516,822 | 1,053,464 | 1,048,575 | — | — | 262,144 | 2,787,174 | 3 | `false` |
| 100K Deflate 回访 | 5,066,864 | 1,618,189 | 1,048,575 | 557,872 | 1,066,340 | — | 931,989 | 3 | `false` |
| 100K Stored 回访 | 5,066,864 | 1,060,317 | 1,048,575 | 0 | — | — | 794,657 | 4 | `false` |
| 100K 局部编辑与流式保存 | 5,066,864 | 1,621,170 | 1,048,547 | 557,872 | — | 262,144 | 6,144,410 | 3 | `false` |

## 上游补充实现与本地验收（2026-12-22）

以下记录来自上游提交 `cddfff6e`，与前述 `2f414ca9` 的验收分开列出。

- **工作树实现**：
  - 更新 [stream.mbt](../../modules/core/src/archive/stream.mbt) 与 [stream_wbtest.mbt](../../modules/core/src/archive/stream_wbtest.mbt)，为 `streamed_local`、`data_descriptor`、`replacement_local_header`/`replacement_local`、`external_local` 和 `central_record` 在 `>= 0xffffffffL` 时启用 ZIP64 编码。
  - 更新 [xlsx-session.ts](../../packages/xlsx/src/core/xlsx-session.ts) 与 [file.ts](../../packages/xlsx/src/worker/file.ts)（`StreamChunk`）。
- **本地与 `test-lab/` 验收**：
  - MoonBit 归档测试通过（Wave 2 158/158 项全通过的一部分）。
  - Node 26.15.1 与 Bun 1.5.0 通过 P25.1（区间重开、编辑 `B1=20`、重算 `D1=52`、`A500`/`B500` 保留）和 P25.2（撤销/重做重算一致；注：`recalculate()` 会推入独立的可撤销修订）；隔离 Node tarball 验证通过 `A5000="far-row-preserved"`。
  - 私有 `test-lab/`（`elliothux/wasmoffice-test` @ `628e10c59f807f60be8432828a0fb165758307d2`，Playwright Chromium `153.0.8010.12`、`xmllint 20914`、`qpdf 11.9.0`、`pdftotext 24.02.0`、`ffmpeg`）通过：`p25-p29-sdk.test.ts`（P25 通过）、`p15-2-stream.spec.ts`（4/4）、`p15-http-range.spec.ts`（6/6）、`wasmoffice-p15-4-checkpoint.spec.ts`（5/5）、`wasmoffice-p15-4-crash-replay.spec.ts`（12/12，含 `ffmpeg` 片段恢复）。
- **已知限制与待验项**：
  - [package.mbt](../../modules/core/src/archive/package.mbt) 读取侧对带 data-descriptor 条目仍保留 `compressed <= 0xffffffffL && decoded <= 0xffffffffL` 守卫。
  - 全量循环与外部语料原件尚未执行，工作树变更尚未发布。
