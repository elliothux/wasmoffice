# P43 自定义函数与嵌入对象

批量求值，缺少插件时仍能阅读并保存。

状态为 `implemented`（工作树已验证，未发布）。功能优先级 P2。依赖 [P34](implemented/p34-atomic-batches-and-plugins.md)。对应 [#2](https://github.com/elliothux/wasmoffice/issues/2)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与边界

扩展 [P34](implemented/p34-atomic-batches-and-plugins.md) 已验证的受信任插件。先交付 XLSX 自定义函数，再交付 DOCX/PPTX 可编辑图形。无插件时仍能看到标准内容并安全另存。自定义函数的外部执行由宿主安排，核心只处理结构化数据。禁止在公式或文档中执行任意脚本。

### 实现归属

公式暂停点放在 [XLSX 求值器](../modules/formats/src/xlsx/formula-evaluate.mbt)，协议与回执归 bridge。自定义对象由对应格式的绘图、关系和保存模块维护。宿主插件只能通过已登记命令更新载荷。

## 实施批次

1. **P43.1 函数登记**。按格式、命名空间与版本校验名称、参数、范围、可变参数、返回类型和易变标志。接入 [公式计算](../modules/formats/src/xlsx/calculation.mbt)、依赖索引与输入提示。冲突、非法参数和缺实现给出明确错误。限制调用数、输入单元格、结果矩阵和待处理字节。
2. **P43.2 暂停与恢复**。计算收集同一轮可执行的独立调用，返回 `udf-required` 与稳定调用号。宿主选择单次或 `evaluateBatch`，绑定会话、修订、计算代次与取消信号。明确定义每个调用的标量、错误或矩阵。完整核对返回集合后恢复计算。拒绝重复、缺失、过期、越界和不规则矩阵，处理循环依赖与溢出阻塞。
3. **P43.3 确认与重放**。外部结果作为有预算的确定性输入进入确认记录。禁止重放触发外部请求。离线时区分有效缓存、过期缓存与未计算。写入文件的持久缓存须宿主明确允许。缓存按函数版本、参数、依赖、模型配置和权限域失效。
4. **P43.4 对象**。`upsertCustomObject` 接收插件 ID、对象 ID、版本、受限载荷、几何与标准 PNG 回退图。可选矢量场景须核验操作、资源、尺寸和嵌套。核心维护 OOXML 图片、命名空间元数据及关系。插件双击编辑经命令队列一次提交。复制重建身份，删除清理孤立资源，拒绝越权写入别的命名空间。
5. **P43.5 参考插件**。先用一个批量查询函数和一个图表对象验证。再逐格式扩展 XLSX 锚点和 PDF 对象。PDF 签名保护与脱敏优先。跨宿主访客 Wasm、非受信任 iframe 和旧插件迁移工具需独立需求及权限验证。

## 验收标准

- 百行相互独立的调用在预算内按轮合并。链式依赖按拓扑分轮。乱序返回按调用号配对。切换文件、改输入、撤销、取消和重开不得重复计费或覆盖新值。核对数组、错误传播与溢出范围。
- 插入、修改、移动、复制、删除对象后逐步撤销重做。卸载插件后独立打开仍显示回退图。再保存、重装后可读取原载荷。缺少资源、非法矢量和过大载荷均不破坏已有对象。
- 扩展私有 `xlsx-formula-assistance.spec.ts`、`wasmoffice-p15-4-crash-replay.spec.ts` 及核心重算用例（注：仓库内无 `xlsx-formula.spec.ts`）。在同步、Worker 和已验证原生宿主对照结果。检查 Wasm 无新增自定义宿主函数导入。

## 交付与验证记录

- 实现模块：`modules/formats/src/xlsx/{udf,udf-validate,udf-cache,udf-eval}.mbt`、`modules/formats/src/{docx,pptx,xlsx,pdf}/custom-objects*.mbt`、`modules/protocol/src/common/p43-custom-objects.mbt` 及各格式 `operations-p43*.mbt` / bridge；TS 层位于 `packages/web-core/src/{udf-validate,udf-runtime,custom-objects-png,custom-objects,recovery-journal}.ts`、`packages/web-core/src/reference-plugins/{batch-lookup-udf,chart-object}.ts`、`packages/xlsx/src/web/udf-host.ts`（DOM-free `./udf-host` 子路径）、`packages/pptx/src/web/custom-objects.ts`、`packages/node/src/xlsx-udf.ts` 与 `packages/react/src/{xlsx/xlsx-udf-status,custom-object-host}.tsx`。
- 公开操作（22 项）：XLSX UDF 6 项（`registerXlsxFunctions`、`unregisterXlsxFunctions`、`listXlsxFunctions`、`setXlsxUdfCachePolicy`、`resumeXlsxUdfCalculation`、`cancelXlsxUdfCalculation`，并在 `replaceXlsx`/`recalculateXlsx` 支持 `replayUdfInputs`）与四格式自定义对象 16 项（`{upsert,delete,duplicate,list}{Docx,Pptx,Xlsx,Pdf}CustomObject(s)`）。
- 验证结果（工具：`moon 0.1.20261218`、`bun 1.5.0`、`ffmpeg 6.1.1`、`Chromium 153.0.8010.12`）：
  - MoonBit 单测：`formats/xlsx` 129/129、`formats/docx` 35/35、`formats/pptx` 55/55、`formats/pdf` 43/43 通过（`p43_udf_wbtest.mbt` 已按职责拆分为 `p43_udf_wbtest.mbt` + `p43_udf_cache_wbtest.mbt`）。
  - 集成测试：`test-lab/tests/integration/p43-functions-and-objects.test.ts` 20/20 通过（359 断言，分拆重构后复跑仍全过），覆盖百行单轮批处理、拓扑分轮、乱序 `callId` 配对、`#SPILL!`、防重复计费、零外呼重放、四格式对象 CRUD/卸载回退/重装恢复/原子拒绝及全部 10 个 `.wasm` 零自定义宿主导入。
  - 浏览器 E2E：`p43-functions-and-objects.spec.ts` 4/4、`xlsx-formula-assistance.spec.ts` 5/5、`wasmoffice-p15-4-crash-replay.spec.ts` 15/15 通过（含 `PPTX restores a File-backed clip` 与 `P43 XLSX UDF crash replay`）。
- 已修复问题：参考插件 `batch-lookup-udf.ts` 改名为 `BATCH_LOOKUP`/`BATCH_LOOKUP_MATRIX` 以避免与内建 `LOOKUP` 冲突；`xlsx-command-sheet.ts` 透传 `replayUdfInputs`；`pptx.ts` 补齐 4 个自定义对象结果类型；`udf-runtime.ts` 修正 1-based `currentRound`；为满足 1000 行上限拆出 `udf-validate.ts` 与 `custom-objects-png.ts`。
- 未覆盖范围：非受信任 iframe / 访客 Wasm 沙箱及旧插件迁移工具不在首批范围内。
