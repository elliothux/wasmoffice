# P49 DOCX 富文本、修订与批注协作

多人同时编辑正文和表格，批注、修订及格式跟随原文。

状态为 `planned`。功能优先级 P2。依赖 [P17](implemented/p17-docx-layout-cjk-and-controls.md)、[P47](p47-collaboration-sdk.md)。对应 [#6](https://github.com/elliothux/wasmoffice/issues/6)。[实施与完成口径](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## P49.1 Story 与文字序列

先开放正文的文字与段落，再开放限定表格单元格、修订和批注。沿用现有 DOCX 编辑、审阅及 Node 接口。`docx.text`、`docx.comments`、`docx.revisions` 分别协商。下列类型属于格式投影，宿主只接触 [P47](p47-collaboration-sdk.md) 房间和 [P51](p51-collaboration-ui.md) 可见选区。

```ts
type StoryPoint = {
  generation: string; storyId: string; left: string | null;
  right: string | null; affinity: "before" | "after";
};
type StoryRange = { start: StoryPoint; end: StoryPoint };
type ReviewMark = {
  revisionId: string; kind: "insert" | "delete"; authorId: string;
  range: StoryRange; observedItems: string[];
};
```

- 用[正文树](../modules/formats/src/docx/main-story-tree.mbt)建立 Story、块、表、行、单元格与内联对象稳定 ID。每个连续文本流用一条富文本序列。段落边界是可寻址标记，带段落身份和样式。表格与嵌入对象在父流占一个原子位置，单元格拥有独立子流。页眉、页脚、脚注等另设 Story，未开放的流保留原部件并拒绝写入。
- 初态将文字连续段映射到源 run 和区间。内部按候选引擎的 UTF-16 规则转换，禁止切断代理对。UI 按字素移动，换行、域、对象和不可拆结构经显式映射。相对位置记录邻居和亲和性。左右均删除时在同一流找可解释的残留边界，无法定位返回失效。分页、缩放、XML run 拆分不改变身份。
- 文字同隙插入沿用 P46 已验证的序列顺序，删除只作用于观察到的项。分段插入带新 ID 的边界，合段移除明确边界并指定保留的段落属性。保留被合并 ID 的映射直到安全回收。拆段与并发输入须保留两者。跨表格、节属性、嵌套控件或删除整个容器时，无法保留另一方写入则转分支。

## P49.2 格式、批注与审阅

1. 将[字符格式](../modules/formats/src/docx/format-character.mbt)映射为带范围的属性更新，区分继承、显式关闭与设值。不同键可合并，同键按因果优先、并发用固定操作序，保留覆盖来源。只覆盖作者见过的项，新插入文字携带输入时有效样式。输出按可兼容属性合并 run，保留不透明属性。字体、行号和像素不参与排序。
2. [批注](../modules/formats/src/docx/comments-range.mbt)以独立线程 ID、回复 ID 和两端相对位置记录。起点贴右侧原文、终点贴左侧原文，外侧插入不扩大选区。中间插入跟随范围。原覆盖内容全部消失时保留孤立线程和可审阅上下文，禁止自动指向相邻段落。解决与回复并发时保留回复并标记待复核。
3. [修订](../modules/formats/src/docx/revisions.mbt)中的建议删除保留文字和删除标记。接受删除或拒绝插入只处理对应修订见过的项。拒绝删除或接受插入只去掉对应标记。相反审阅决定并发时保留双方决定并阻止有歧义的保存。修订作者由服务端确定。个人撤销与接受修订分开，撤销批注不得删掉他人回复。
4. [保护](../modules/formats/src/docx/protection.mbt)、控件锁、域边界和只批注权限由服务端重新验证。输入法组合期间暂存本地草稿，用相对位置跟进远端。结束时只提交一次，目标删除时导出草稿或重选位置。禁止把预编辑文本作为修订或在线状态发送。

## P49.3 参考与实现边界

| 具体实现 | 采用和验证的部分 |
| --- | --- |
| [BetterOffice Story 映射](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/docx-edit/src/lib.rs#L32-L47) | 对照 `TextRef`、段落 embed、run 属性和 `ins/del`。把每个表格子流与现有 MoonBit 结构对应，不直接序列化第三方 schema |
| [sticky_positions.rs](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/docx-edit/src/sticky_positions.rs)、[Yjs RelativePosition](https://docs.yjs.dev/api/relative-positions) | 对照 `sticky_index`、`sticky_offset` 和删除后解析失败。为批注、选区、撤销使用相同映射 |
| [DocUndoManager](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/docx-edit/src/undo.rs)、[ONLYOFFICE 外部光标](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/word/Editor/CollaborativeEditing.js#L478) | 核对锚点历史、捕获边界和 `Update_ForeignCursorPosition`。光标随布局重投影，撤销不回退远端内容 |

## 验收标准

- 手工样本 `甲🍎乙`，A 批注苹果，B 在苹果前插入 X。批注仍只指苹果。建议删除后原文视图能看到苹果，拒绝后恢复，接受后原文消失且线程可找回。另测并发拆段和输入、跨段格式、组合字符、双向文字、多人同位输入、冲突审阅和回复后撤销。
- 对真实含编号、表格、图片、页眉和受保护控件的 DOCX，在两台 Worker 和 Node 交错投递，套用 [P46](p46-transaction-sync.md) 调度。比较规范化 Story、修订作者、锚点和下一次编辑。独立重开 XML 核对成对范围、关系和未修改部件。禁止未解决锚点丢失后仍报告保存成功。
- 以 10 万字、1,000 个批注和 1 万次单字编辑量测峰值、增量和重排段数。第一轮单次编辑最多触及 10 万个文字单元和 1,024 个块，超限或取消不产生半批。记录额外堆用量，验证局部输入不扫描所有 Story。
- 在 `test-lab/` 扩展并运行 `bun run test:browser -- tests/browser/docx-comments.spec.ts tests/browser/docx-tracking.spec.ts tests/browser/docx-cell-tracking.spec.ts --reporter=list`。加入输入法期间撤权与断网恢复。
