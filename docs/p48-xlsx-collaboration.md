# P48 XLSX 行列身份、公式与个人撤销

多人同时插行、填值和输入公式，修改仍指向原来的数据。

状态为 `planned`。功能优先级 P2。依赖 [P16](implemented/p16-xlsx-calculation-and-data-parity.md)、[P25](implemented/p25-xlsx-sparse-streaming.md)、[P47](p47-collaboration-sdk.md)。对应 [#6](https://github.com/elliothux/wasmoffice/issues/6)。[实施与完成口径](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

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
2. 在 [行块](../modules/formats/src/xlsx/row-blocks.mbt)及[稀疏修改](../modules/formats/src/xlsx/sparse-edits.mbt)旁维护带可见长度的平衡树和 ID 区间反查。按秩找 ID、按 ID 求秩，目标为对数级查找加命中片段数。分裂、合并片段不改变身份。远端变更仅失效受影响的索引。保存沿用[流式合并](../modules/formats/src/xlsx/sheet-merge-stream.mbt)。
3. 先做可验证的参考实现。按 [P46 结构操作顺序](p46-transaction-sync.md#引擎与格式之间如何传递操作)重放。插入放在已知缝隙右邻之前，末端用哨兵。同隙批次内部保持连续。删除仅隐藏已观察到的 ID，保留缝隙。晚到操作从受影响前缀重算，索引优化须与参考实现逐步比对。固定网格上限处不得挤掉有数据、格式或引用的尾部。越界组合由服务端拒绝并保留分支。

## P48.2 公式与并发写入

- 扩展[轴引用](../modules/formats/src/xlsx/axis-reference.mbt)与[复制偏移](../modules/formats/src/xlsx/formula-shift.mbt)。在作者前沿把公式解析成保留原 token 的树，绑定公式格、表、名称作用域与端点 ID。重命名重写可识别引用并重新转义。绝对标志控制复制偏移，结构变化仍追随目标。复制填充先按作者视图平移相对分量，再绑定目标。单点目标删除输出 `#REF!`。
- 范围以首尾成员为内边界，内部插入包含，两侧外插排除。删端点向内寻找首尾幸存者，全删为 `#REF!`。整行列、表结构引用各用独立规则。按最终顺序序列化，更新[依赖索引](../modules/formats/src/xlsx/formula-dependency-index.mbt)，重算受影响闭包。协商日期系统、时区、易失值输入和计算版本。动态地址或外部源无法判定时保护关联区域，禁止广播缓存冒充计算结果。
- 一个格的常量、公式和清空互斥。内容用多值寄存器，仅移除本次写入已观察到的候选。并发等值可合并显示并保留来源。并发异值用固定操作序选临时展示值，显示冲突并阻止权威保存。显式解决需带全部候选 ID，新候选到达则重审。样式按独立属性合并。仅当双方协商此能力时启用，P47 的基础模式仍保留拒绝分支。
- 首批只开放身份安全的插删、普通公式和无重名的表操作。删表与编辑、同名表或名称冲突、删除轴与并发写入需可找回被隐藏内容。筛选视图属于个人。排序是范围置换，合并、数组溢出、表扩缩与共享筛选属于结构操作。先按[合并检查](../modules/formats/src/xlsx/merge-edit.mbt)和[轴编辑](../modules/formats/src/xlsx/axis-edit.mbt)验证整个读写集，过期或交叉影响不能证明安全时拒绝整批。

## P48.3 个人撤销

拟议 `room.undo({ transactionId, signal })` 与 `room.redo({ transactionId, signal })` 由服务端验证作者和当前授权，返回新事务收据或含目标的冲突。与编辑器快捷键共用 [P46](p46-transaction-sync.md) 的本人历史。撤回内容候选只移除该作者本次贡献。撤销插行须检查他人新增格、公式引用和表结构，存在依赖时先预演并拒绝破坏性逆操作。撤销删除只取消本人删除标记。人工接受的 Agent 批次保留执行者、批准者与批次 ID，不能用普通撤销冒充 Agent。

## 算法与对照

| 参考 | 对照点 |
| --- | --- |
| [ONLYOFFICE 行列重映射](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/cell/model/CollaborativeEditing.js#L368-L445) | 用 `getRecalcIndexSave` 的行列重算场景检验位置漂移。复制协议使用稳定身份 |
| [BetterOffice 协作范围](https://docs.betteroffice.dev/docs/collaboration)、[删除与撤销](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/betteroffice-xlsx/tests/collaborative_delete_undo.rs) | 对照 `assert_refusal_policy_preserves_peer_edits`。结构能力未验证前保留拒绝，不能据此声称上游已支持并发插删 |
| [工作表测试](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/betteroffice-xlsx/tests/collaborative_sheets.rs)、[名称测试](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/betteroffice-xlsx/tests/collaborative_names.rs) | 比较新增表与原表写入、名称作用域及保真。用 [Univer OT](https://docs.univer.ai/zh-CN/overview/features/shared/collaboration) 的并发意图作行为对照 |

## 验收标准

- C1:C5 为 1 至 5。A 在原 C3 前插两行填 10、20，B 离线在 D1 输入 `=SUM(C1:C5)`。合并后 D1 为 `=SUM(C1:C7)`，结果 45，原 C5 为 C7。交换顺序和重发结果相同。另测端点外插、删光、复制 `=$C1+C$1`、跨表改名和同格冲突后个人撤销。前期 JS 两副本的 `a,b,x,y,c,d,e` 序列试验仅检查身份映射，公式仍待验证。
- 用真实带表、名称和未识别部件的 XLSX 及百万行稀疏样本。在相同编辑数下比较 1 万与百万行空轴，初态身份片段数相同。插删 1,000 批后记录索引字节、重算格数和进程峰值。首轮限制协作索引额外 32 MiB，超额在提交前拒绝。取消重算与导出不改变原件。独立读取 XML 核对地址、结果、名称、关系与未修改部件。
- 沿用 P46 三人加 Agent 随机调度。两个真实 Worker 和 Node 服务同测。在 `test-lab/` 扩展并运行 `bun run test:browser -- tests/browser/xlsx-axis.spec.ts tests/browser/p15-2-stream.spec.ts tests/browser/xlsx-table-axis.spec.ts --reporter=list`。未通过的操作维持受限能力。
