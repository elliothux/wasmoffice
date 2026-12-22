# P25 XLSX 大表回访、局部编辑与流式保存

编辑首屏单元格，回访远行，安全保存并恢复。

状态为 `working-tree-verified`（工作树已实现并经本地验证，待补 `test-lab/` 浏览器回归与正式发布）。功能优先级 P1。依赖 [P15](implemented/p15-streaming-runtime-and-recovery.md)、[P16](implemented/p16-xlsx-calculation-and-data-parity.md)。对应 [#5](https://github.com/elliothux/wasmoffice/issues/5)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与交付边界

从 [P15.2](implemented/p15-streaming-runtime-and-recovery.md#p152-docx-与-xlsx-按需读取和-ooxml-流式保存) 和 [P16](implemented/p16-xlsx-calculation-and-data-parity.md) 接手。首批面向区间打开的 XLSX。先支持单张表内已有普通数值单元格的值替换，再扩展到空白位置和文本。结构改动、数组公式、外部引用和复杂样式继续走完整检查。

[行块](../modules/formats/src/xlsx/row-blocks.mbt)每块 256 行，缓存 1 MiB。`rewind_rows` 重新打开条目。[修订检查](../modules/formats/src/xlsx/session.mbt)默认触发 `finish_row_blocks`，缺块时顺序解压并反复拼接字节。直接跳过检查会遗漏保护和重算。[保存计划](../modules/formats/src/xlsx/save-stream.mbt)还会跳过未完成的表。因此先验证写回，再让用户提交局部修改。

## 实施批次

### P25.1 建立基线并恢复远行读取

1. 扩展私有 `tests/browser/p15-2-stream.spec.ts`。保留原 5 万行末行写入。另备 10 万行压缩表、相同内容的存储条目、含跨块长行和稀疏行号的变体。两次冷启动分别测回访和首次编辑。
2. 扩展[已有峰值计量](../modules/core/src/archive/reader-metrics.mbt)，在 [EntryStream](../modules/core/src/archive/stream.mbt) 统计压缩读取量、解压量与重复读取量。区分宿主区间缓存、行块、字典和候选输出的峰值。基线与修改版使用同一输入、预算、字体和浏览器。
3. 将行号到 XML 原始偏移的索引与解压恢复点分开。存储条目可按偏移读。Deflate 每约 4096 行或 1 MiB 解压量寻找下一个可恢复块边界。保留压缩字节与位偏移、解压偏移、最多 32 KiB 字典、校验进度。行跨边界时从行首前的恢复点解码。参考 [zlib 块索引示例](https://github.com/madler/zlib/blob/v1.3.1/examples/zran.c)。
4. 先核对固定 flate 的块边界与位恢复能力。缺能力时在解码层补最小接口和差分用例。禁止从任意行偏移直接重启。索引按源身份、条目与版本隔离，纳入缓存预算。淘汰后退至更早恢复点或顺序读。局部命中不能替代整条目 CRC 校验。

### P25.2 分块合并写回

1. 扩展归档替换条目来源，允许有界生产下一块，复用现有 `StreamWriter` 的暂停、取消、偏移和最终校验。先用独立构造的修改集验证写回。避免构造整张表的 `Bytes`、XML 树及压缩副本。
2. 按表身份、行列顺序合并源 XML 与最新修改。保留未改片段、行属性、未知命名空间、扩展、关系与压缩媒体。处理空行、缺失单元格、插入顺序、转义、维度和共享字符串计数。重写条目按实际输出更新 CRC、长度、目录和偏移，沿用 ZIP32/ZIP64 边界。
3. 对同一修订固定修改集。源版本变化、缺块、超限、损坏和取消时放弃临时输出。只有 `validated` 且宿主写入成功才推进保存屏障。重复保存、保存后再编辑均须从正确基线生成。

### P25.3 接入编辑、计算和历史

1. 在工作表状态持有按坐标排序的稀疏修改。查询、视口、复制、计算与保存共用一个合并读取入口。区分未加载、空值、清除和显式写入。新索引窗口不得覆盖已改值。
2. 先确定工作簿和表保护、合并锚点、验证、表格和公式依赖。使用[依赖索引](../modules/formats/src/xlsx/formula-dependency-index.mbt)。未读尾部可能包含约束或引用 A2 的公式。缺证据时先有界扫描，必要时走完整检查或明确拒绝。禁止把未知依赖当作无依赖。
3. 接入[原事务](../modules/formats/src/xlsx/transaction.mbt)与已确认日志，记录写入前后值、内容修订、选择和必要的确定性输入。撤销后清空无效修改。结构操作先把局部修改安全并入完整状态。保留公式缓存、图表与透视维护规则。

### P25.4 保存与恢复联调

沿用 [区间会话](../packages/wasm/src/range-session.ts) 与 [保存目标](../packages/web-core/src/save-stream.ts)。Worker 调度补读和取消，按修订丢弃过期回执。把相同测试分别跑在本地文件与固定版本的 HTTP 源上。记录最后确认事务、保存屏障和失败时的可恢复副本。

## 验收标准

| 操作 | 通过条件 |
| --- | --- |
| 中间行 → 末行 → 已淘汰的中间行 | 与顺序解压逐值一致。有恢复点的样本从非零位置恢复，重复解压量低于基线。预算不足、跨块行、错误 CRC 均按预期处理 |
| 冷启动编辑 A2，再跳到远行并返回 | 已证明可局部编辑的样本不构建整表，查询、复制和视口一致。分别报告必要扫描量与常驻数据量 |
| 将 A2 从 2 改为 7，末行含 `=A2*3` | 结果从 6 变 21，撤销为 6，重做为 21。跨表和整列依赖不返回过期值。保护拒绝时修订、历史不变 |
| 保存、重开、第二次保存 | 独立 ZIP/XML 检查 A2、末行、关系、公式缓存和未改媒体。修改条目允许顺序扫描，驻留块和缓冲不超预算。记录两档行数的峰值 |
| 中途取消、HTTP 版本改变、写入失败、终止 Worker | 原件与确认日志可用，恢复后能撤销、重做与重试。未完成输出不记为已保存 |

根目录 `bun run build` 后在 `test-lab/` 定向运行 `bun run test:browser -- tests/browser/p15-2-stream.spec.ts --reporter=list`。涉及版本或日志时扩展 `p15-http-range.spec.ts`、`wasmoffice-p15-4-crash-replay.spec.ts` 与 `wasmoffice-p15-4-checkpoint.spec.ts`。单报耗时不能证明消除了整表物化。

## 工作树实现与本地验收（2026-12-22）

- **工作树实现**：
  - 更新 [stream.mbt](../modules/core/src/archive/stream.mbt) 与 [stream_wbtest.mbt](../modules/core/src/archive/stream_wbtest.mbt)，为 `streamed_local`、`data_descriptor`、`replacement_local_header`/`replacement_local`、`external_local` 和 `central_record` 在 `>= 0xffffffffL` 时启用 ZIP64 编码。
  - 更新 [xlsx-session.ts](../packages/xlsx/src/core/xlsx-session.ts) 与 [file.ts](../packages/xlsx/src/worker/file.ts)（`StreamChunk`）。
- **本地与 `test-lab/` 验收**：
  - MoonBit 归档测试通过（Wave 2 158/158 项全通过的一部分）。
  - Node 26.15.1 与 Bun 1.5.0 通过 P25.1（区间重开、编辑 `B1=20`、重算 `D1=52`、`A500`/`B500` 保留）和 P25.2（撤销/重做重算一致；注：`recalculate()` 会推入独立的可撤销修订）；隔离 Node tarball 验证通过 `A5000="far-row-preserved"`。
  - 私有 `test-lab/`（`elliothux/wasmoffice-test` @ `628e10c59f807f60be8432828a0fb165758307d2`，Playwright Chromium `153.0.8010.12`、`xmllint 20914`、`qpdf 11.9.0`、`pdftotext 24.02.0`、`ffmpeg`）通过：`p25-p29-sdk.test.ts`（P25 通过）、`p15-2-stream.spec.ts`（4/4）、`p15-http-range.spec.ts`（6/6）、`wasmoffice-p15-4-checkpoint.spec.ts`（5/5）、`wasmoffice-p15-4-crash-replay.spec.ts`（12/12，含 `ffmpeg` 片段恢复）。
- **已知限制与待验项**：
  - [package.mbt](../modules/core/src/archive/package.mbt) 读取侧对带 data-descriptor 条目仍保留 `compressed <= 0xffffffffL && decoded <= 0xffffffffL` 守卫。
  - 全量循环与外部语料原件尚未执行，工作树变更尚未发布。
