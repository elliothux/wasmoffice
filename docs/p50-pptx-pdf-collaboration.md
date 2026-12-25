# P50 PPTX 对象与 PDF 批注协作

多人编排幻灯片、编辑对象，协作批注 PDF 和填写表单。

状态为 `planned`。功能优先级 P2。依赖 [P18](implemented/p18-pdf-rendering-editing-and-conversion.md)、[P19](implemented/p19-pptx-graphics-smartart-and-motion.md)、[P47](p47-collaboration-sdk.md)、[P49](p49-docx-collaboration.md)。对应 [#6](https://github.com/elliothux/wasmoffice/issues/6)。[实施与完成口径](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## P50.1 幻灯片、形状和层级

[P47](p47-collaboration-sdk.md) 的房间按 `pptx.slides`、`pptx.shapes`、`pptx.text` 独立授权。先做重排和普通图形，再做组、连接线及文字。仍通过现有演示编辑命令提交，拖动过程中只发送可丢弃预览。松手后将目标、位置和坐标系转换为一条语义操作。

```ts
type Move = {
  opId: string; nodeId: string; parentId: string; beforeId: string | null;
  transform: readonly [number, number, number, number, number, number];
  parentRevision: string;
};
type AnnotationTarget = {
  generation: string; pageId: string; annotationId: string;
  quadPoints: readonly number[];
};
```

- 初态绑定 `SlideId`、`ShapeId`、组 ID、连接端与关系，复制分配新身份并为内部引用建映射。稳定身份跨调序和重新分组保留。`spId`、当前页码和数组下标只作局部投影。母版、版式、媒体、备注和动画依赖无法验证时拒绝关联修改。
- 第一版用确定性重放。保存创建、移动、删除和已观察前沿。按 [P46 的拓扑顺序](p46-transaction-sync.md#引擎与格式之间如何传递操作) 重放，晚到操作先退回公共前缀，重算余下移动。每次检查父节点存活、类型、祖先链和相邻锚点，再原子解除旧边、插入新边。禁止自环、多父、跨页悬挂和锚点猜测。失效操作带原因进入冲突记录。并发同对象迁移仅一个可见位置，保留另一意图。快照须能重放仍可晚到的后缀。
- 组装和拆组以整批变更子树。用[组坐标](../modules/formats/src/pptx/group-geometry.mbt)将世界矩阵转换至新父局部空间，按统一单位和舍入规则输出。奇异矩阵、过期父变换和不可表达的剪切拒绝。填充与文字可独立合并，移动与缩放共享几何字段组。并发不相容的绝对变换要求选择，不按网络到达顺序叠加。
- [放映顺序](../modules/formats/src/pptx/slide-order.mbt)、[组关系](../modules/formats/src/pptx/object-group.mbt)与[文字编辑](../modules/formats/src/pptx/text-edit.mbt)共用身份表。文本框和表格格内沿用 [P49](p49-docx-collaboration.md) 文字和边界算法，保留 DrawingML 自身段落属性。对象删除与写入并发时保留可导出的被删对象及写入。图片按摘要引用 P47 附件，缺失时整个批次等待或拒绝。

## P50.2 PDF 的受限协作

PDF 默认拒绝正文与结构并发。单独开放 `pdf.annotations`、`pdf.forms`。源代次绑定页面身份、原始几何和字段树。复用[批注](../modules/formats/src/pdf/input-annotation-edit.mbt)、[回复](../modules/formats/src/pdf/input-annotation-threads.mbt)、[字段](../modules/formats/src/pdf/input-fields.mbt)和[外观](../modules/formats/src/pdf/input-field-appearance.mbt)。

1. 高亮记录页面用户空间四边形、文本定位与源版本。统一旋转、裁剪框和缩放逆变换，拒绝非有限或越界坐标。新增批注、回复分别赋 ID，回复按父 ID 排列。并发删除与回复保留孤立线程，解决前阻止丢失内容的导出。
2. 普通文本、复选、单选和选项字段按逻辑字段身份合并。同字段的所有 Widget、可见值和外观一起提交。独立字段可并行，同字段并发异值保留候选并要求选择。检查只读、最大长度、合法选项及现有文档限制。禁止执行文件脚本。
3. 编辑源文字、换页、旋转原页、证书签名及[永久脱敏](../modules/formats/src/pdf/input-redaction.mbt)仅允许关闭共享写入后在独立副本执行。成功替换源时换代，旧房间写入、锚点和附件不自动迁移。脱敏输出禁止附带旧历史，宿主另行决定受限历史的隔离与清理。受签名限制且不能安全增量写入的文档保持只读。

## P50.3 算法出处

| 参考位置 | 用途 |
| --- | --- |
| [Kleppmann 等的可移动树](https://martin.kleppmann.com/2021/10/07/crdt-tree-move-operation.html)、[Loro Tree](https://loro.dev/docs/tutorial/tree) | 对照乱序移动的撤回、应用和重做，以及子树、循环和同级顺序。先用全量重放作判定基准，再优化受影响后缀 |
| [BetterOffice 幻灯片顺序测试](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/pptx/src/collaboration/slideOrder.test.ts)、[DeckUndoManager](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/pptx-edit/src/undo.rs) | 比较调序后的活动页和批次历史。撤销分组前重新检查他人新增的成员 |
| [ONLYOFFICE 演示光标](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/slide/Editor/CollaborativeEditing.js#L571)、[PDF 光标](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/pdf/src/CollaborativeEditing.js#L113) | 对照 `Update_ForeignCursorPosition` 在文本框、表格和页面间的定位 |
| [PDF 批注变更](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/pdf/src/history/annotsChanges.js)、[表单变更](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/pdf/src/history/formsChanges.js) | 对照可单独记录的属性、回复和字段变化。授权范围限上列操作 |

## 验收标准

- 用真实带组、连接线、媒体和母版的 PPTX。A 将 G1 挂到 G2，B 同时反向挂接。所有投递顺序得到同一无环树及同一冲突。另测调序时编辑旧页、删图时改字、重挂后撤销、重复附件。独立检查 XML 的唯一父节点、关系、连接端、顺序及未改部件。
- 用带旋转页面、裁剪框、回复和多 Widget 的 PDF。两端分别高亮和填写，Node 重开核对四边形偏差不超过 0.01 点、字段值、外观与回复。验证同字段冲突、撤权、换代、签名和脱敏拒绝，旧副本无法写回。
- 首轮限制组深 64、每批移动 256 个节点、单附件 16 MiB。阈值、超限、循环和中途取消均验证原子性。套用 P46 调度并核对两端真实 Worker。于 `test-lab/` 扩展并运行 `bun run test:browser -- tests/browser/pptx-member-regroup.spec.ts tests/browser/pptx-connector-groups.spec.ts tests/browser/c0-pdf-forms.spec.ts --reporter=list`。
