# P48 XLSX 行列身份、公式与个人撤销

多人同时插行、填值和输入公式，修改仍指向原来的数据。

状态为 `implemented`（随 `0.0.4` 发布）。功能优先级 P2。依赖 [P16](p16-xlsx-calculation-and-data-parity.md)、[P25](p25-xlsx-sparse-streaming.md)、[P47](p47-collaboration-sdk.md)。对应 [#6](https://github.com/elliothux/wasmoffice/issues/6)。[实施与完成口径](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## P48.1 先固定格子身份

[P47](p47-collaboration-sdk.md) 先开放普通格输入。本阶段逐项协商 `xlsx.axis`、`xlsx.formula` 和 `xlsx.sheet`。继续用原编辑器与 Node 命令。用户仍输入 A1 地址。MoonBit 在命令对应的修订上完成解析和权限校验，跨端传递下列语义。过期的绝对地址要求刷新，不能在最新视图重新解释。

```ts
type AxisId = { seed: string; index: number } | { insert: string; offset: number };
type CellKey = { sheet: string; row: AxisId; column: AxisId };
type CellRef = { target: CellKey; absoluteRow: boolean; absoluteColumn: boolean };
type InsertRun = {
  sheet: string; axis: "row" | "column"; left: AxisId | null;
  right: AxisId | null; opId: string; count: number;
};
```

1. `SheetId` 在初态绑定工作簿关系。改名和调序不换 ID。新增表使用创建操作 ID。`RowAxisId` 和 `ColAxisId` 的 seed 绑定代次、表和轴。初始整条轴用连续区间表示，插入区间用操作 ID 加相对偏移。空格无实体，无需创建百万个 CRDT 元素。
2. 在 [行块](../../modules/formats/src/xlsx/row-blocks.mbt)及[稀疏修改](../../modules/formats/src/xlsx/sparse-edits.mbt)旁维护带可见长度的平衡树和 ID 区间反查。按秩找 ID、按 ID 求秩，目标为对数级查找加命中片段数。分裂、合并片段不改变身份。远端变更仅失效受影响的索引。保存沿用[流式合并](../../modules/formats/src/xlsx/sheet-merge-stream.mbt)。
3. 参考实现 `RefAxisReplay` 与索引树 `AxisTree` 已并存验证。按 [P46 结构操作顺序](p46-transaction-sync.md#引擎与格式之间如何传递操作)重放。插入放在已知缝隙右邻之前，末端用哨兵。同隙批次内部保持连续。删除仅隐藏已观察到的 ID，保留缝隙。固定网格上限为 `ExcelMaxRows = 1,048,576`、`ExcelMaxCols = 16,384`，协作索引预算上限 `DefaultMaxIndexBytes = 32 MiB`。越界组合由服务端拒绝并保留分支。

## P48.2 公式与并发写入

- 扩展[轴引用](../../modules/formats/src/xlsx/axis-reference.mbt)与[复制偏移](../../modules/formats/src/xlsx/formula-shift.mbt)。在作者前沿把公式解析成保留原 token 的树，绑定公式格、表、名称作用域与端点 ID。重命名重写可识别引用并重新转义。绝对标志控制复制偏移，结构变化仍追随目标。复制填充先按作者视图平移相对分量，再绑定目标。单点目标删除输出 `#REF!`。
- 范围以首尾成员为内边界，内部插入包含，两侧外插排除。删端点向内寻找首尾幸存者，全删为 `#REF!`。整行列、表结构引用各用独立规则。按最终顺序序列化，更新[依赖索引](../../modules/formats/src/xlsx/formula-dependency-index.mbt)，重算受影响闭包。协商日期系统、时区、易失值输入和计算版本。动态地址或外部源无法判定时保护关联区域，禁止广播缓存冒充计算结果。
- 一个格的常量、公式和清空互斥。内容用多值寄存器（`CellRegister`），仅移除本次写入已观察到的候选。并发等值可合并显示并保留来源。并发异值用固定操作序选临时展示值，显示冲突并阻止权威保存。显式解决需带全部候选 ID，新候选到达则重审。样式（`CellStyleMap`）按独立属性合并。仅当双方协商此能力时启用，P47 的基础模式仍保留拒绝分支。
- 首批只开放身份安全的插删、普通公式和无重名的表操作。删表与编辑、同名表或名称冲突、删除轴与并发写入需可找回被隐藏内容。筛选视图属于个人。排序是范围置换，合并、数组溢出、表扩缩与共享筛选属于结构操作。先按[合并检查](../../modules/formats/src/xlsx/merge-edit.mbt)和[轴编辑](../../modules/formats/src/xlsx/axis-edit.mbt)验证整个读写集，过期或交叉影响不能证明安全时拒绝整批。

## P48.3 个人撤销

`room.undo({ transactionId, signal })` 与 `room.redo({ transactionId, signal })` 由服务端验证作者和当前授权，返回新事务收据或含目标的冲突。与编辑器快捷键共用 [P46](p46-transaction-sync.md) 的本人历史。撤回内容候选只移除该作者本次贡献。撤销插行须检查他人新增格、公式引用和表结构，存在依赖时先预演并拒绝破坏性逆操作。撤销删除只取消本人删除标记。人工接受的 Agent 批次保留执行者、批准者与批次 ID，不能用普通撤销冒充 Agent。

## 算法与对照

| 参考 | 对照点 |
| --- | --- |
| [ONLYOFFICE 行列重映射](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/cell/model/CollaborativeEditing.js#L368-L445) | 用 `getRecalcIndexSave` 的行列重算场景检验位置漂移。复制协议使用稳定身份 |
| [BetterOffice 协作范围](https://docs.betteroffice.dev/docs/collaboration)、[删除与撤销](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/betteroffice-xlsx/tests/collaborative_delete_undo.rs) | 对照 `assert_refusal_policy_preserves_peer_edits`。结构能力未验证前保留拒绝，不能据此声称上游已支持并发插删 |
| [工作表测试](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/betteroffice-xlsx/tests/collaborative_sheets.rs)、[名称测试](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/betteroffice-xlsx/tests/collaborative_names.rs) | 比较新增表与原表写入、名称作用域及保真。用 [Univer OT](https://docs.univer.ai/zh-CN/overview/features/shared/collaboration) 的并发意图作行为对照 |

## 已交付实现与验证结果

- **MoonBit 实现**（`modules/collaboration/src/xlsx/`）：`types.mbt`、`axis_tree.mbt`（`AxisTree`）、`axis_replay.mbt`（`RefAxisReplay`）、`formula.mbt`、`formula_eval.mbt`、`mv_register.mbt`（`CellRegister`、`CellStyleMap`）、`workbook.mbt`（`XlsxCollabWorkbook`、`SheetState`、`DependencyIndex`）、`workbook_ops.mbt`、`xlsx_test.mbt`、`xlsx_fuzz_test.mbt`。
- **Wasm 边界说明**：`modules/collaboration/src/replica/session.mbt` 的 `ReplicaSession::dispatch` 暴露 9 个 XLSX 操作（`xlsxAddSheet`、`xlsxRenameSheet`、`xlsxInsertRows`、`xlsxDeleteRows`、`xlsxSetCell`、`xlsxSetFormula`、`xlsxEvalCell`、`xlsxFormula`、`xlsxDigest`），尚未序列化暴露 `AxisId` `CellWriteOp` 重放、`xlsxBlockingConflicts`、`xlsxResolveConflict`、`xlsxUndo` 与 `xlsxRedo`。因此多值寄存器冲突阻断保存与个人撤销拒绝通过编译后的 WasmGC `runMoonCollabTests("xlsx")` 验证，WebSocket 分支冲突与显式解决通过 Chromium 端到端验证。
- **单元与集成测试**：
  - `modules/collaboration` 的 `xlsx` 包：9/9 通过（`wasm-gc` 与 `native`，纳入 Wave 2 汇总 55/55）。
  - `test-lab/tests/integration/p48-xlsx-collaboration.test.ts`：4/4 通过（含负向 `before_rank` 校验；纳入 P46–P52 集成总计 31/31、530 个 `expect()` 断言）。
- **Chromium E2E（Playwright，`test-lab/`）**：
  - `tests/browser/p48-xlsx-collaboration.spec.ts`：3/3 通过（8.6s）——双上下文接入 `/collaboration.wasm`（`C1:C5=1..5`，A 在 C3 前插 2 行填 `10, 20`，B 离线写 `D1=SUM(C1:C5)`，重连补发后两端收敛为 `D1="=SUM(C1:C7)"=45` 且原 C5 移至 C7，归一化摘要一致，服务端保存并独立 OOXML 重开）；外插排除（`=SUM(C2:C6)=15`）、跨表改名转义（`='Q1''s Data'!C6=5`）、删首端点收缩（`14`）、全删 `#REF!`、非法操作保护摘要与分支显式丢弃（`resolveConflict(..., "discard-local")`）；WasmGC `runMoonCollabTests("xlsx")` 覆盖多值寄存器冲突阻断保存、个人撤销依赖拒绝、删除墓碑隔离、Agent 批次守卫、10K/1M 等片段数、1,000 批 `<= 32 MiB` 与 3 人 + 1 Agent 随机收敛。
  - 既有回归扩展通过：`p15-2-stream.spec.ts` 5/5、`xlsx-axis.spec.ts` 3/3、`xlsx-table-axis.spec.ts` 2/2。
- **未验证范围**：`ReplicaSession::dispatch` 尚未暴露序列化 `AxisId`、`xlsxUndo`/`xlsxRedo` 及 MV-Register 冲突直通指令；实时多人广域网延迟与非 Node 多语言绑定未测。
