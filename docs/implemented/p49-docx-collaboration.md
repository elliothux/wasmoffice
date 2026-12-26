# P49 DOCX 富文本、修订与批注协作

多人同时编辑正文和表格，批注、修订及格式跟随原文。

状态为 `implemented`（随 `0.0.4` 发布）。功能优先级 P2。依赖 [P17](p17-docx-layout-cjk-and-controls.md)、[P47](p47-collaboration-sdk.md)。对应 [#6](https://github.com/elliothux/wasmoffice/issues/6)。[实施与完成口径](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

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

- 用[正文树](../../modules/formats/src/docx/main-story-tree.mbt)建立 Story、块、表、行、单元格与内联对象稳定 ID。每个连续文本流用一条富文本序列。段落边界是可寻址标记，带段落身份和样式。表格与嵌入对象在父流占一个原子位置，单元格拥有独立子流。页眉、页脚、脚注等另设 Story，未开放的流保留原部件并拒绝写入。
- 初态将文字连续段映射到源 run 和区间。内部按候选引擎的 UTF-16 规则转换，禁止切断代理对。UI 按字素移动，换行、域、对象和不可拆结构经显式映射。相对位置记录邻居和亲和性。左右均删除时在同一流找可解释的残留边界，无法定位返回失效。分页、缩放、XML run 拆分不改变身份。
- 文字同隙插入沿用 P46 已验证的序列顺序，删除只作用于观察到的项。分段插入带新 ID 的边界，合段移除明确边界并指定保留的段落属性。保留被合并 ID 的映射直到安全回收。拆段与并发输入须保留两者。跨表格、节属性、嵌套控件或删除整个容器时，无法保留另一方写入则转分支。

## P49.2 格式、批注与审阅

1. 将[字符格式](../../modules/formats/src/docx/format-character.mbt)映射为带范围的属性更新，区分继承、显式关闭与设值。不同键可合并，同键按因果优先、并发用固定操作序，保留覆盖来源。只覆盖作者见过的项，新插入文字携带输入时有效样式。输出按可兼容属性合并 run，保留不透明属性。字体、行号和像素不参与排序。
2. [批注](../../modules/formats/src/docx/comments-range.mbt)以独立线程 ID、回复 ID 和两端相对位置记录。起点贴右侧原文、终点贴左侧原文，外侧插入不扩大选区。中间插入跟随范围。原覆盖内容全部消失时保留孤立线程和可审阅上下文，禁止自动指向相邻段落。解决与回复并发时保留回复并标记待复核。
3. [修订](../../modules/formats/src/docx/revisions.mbt)中的建议删除保留文字和删除标记。接受删除或拒绝插入只处理对应修订见过的项。拒绝删除或接受插入只去掉对应标记。相反审阅决定并发时保留双方决定并阻止有歧义的保存。修订作者由服务端确定。个人撤销与接受修订分开，撤销批注不得删掉他人回复。
4. [保护](../../modules/formats/src/docx/protection.mbt)、控件锁、域边界和只批注权限由服务端重新验证。输入法组合期间暂存本地草稿，用相对位置跟进远端。结束时只提交一次，目标删除时导出草稿或重选位置。禁止把预编辑文本作为修订或在线状态发送。

## P49.3 参考与实现边界

| 具体实现 | 采用和验证的部分 |
| --- | --- |
| [BetterOffice Story 映射](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/docx-edit/src/lib.rs#L32-L47) | 对照 `TextRef`、段落 embed、run 属性和 `ins/del`。把每个表格子流与现有 MoonBit 结构对应，不直接序列化第三方 schema |
| [sticky_positions.rs](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/docx-edit/src/sticky_positions.rs)、[Yjs RelativePosition](https://docs.yjs.dev/api/relative-positions) | 对照 `sticky_index`、`sticky_offset` 和删除后解析失败。为批注、选区、撤销使用相同映射 |
| [DocUndoManager](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/docx-edit/src/undo.rs)、[ONLYOFFICE 外部光标](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/word/Editor/CollaborativeEditing.js#L478) | 核对锚点历史、捕获边界和 `Update_ForeignCursorPosition`。光标随布局重投影，撤销不回退远端内容 |

## 已交付实现与验证结果

- **MoonBit 实现**（`modules/collaboration/src/docx/`）：`types.mbt`、`story.mbt`（`StoryState`、`DocxCollabDoc`）、`stream.mbt`、`editing.mbt`（`DocxEditBatch`）、`formatting.mbt`、`review.mbt`、`sync.mbt`、`docx_test.mbt`、`docx_perf_test.mbt`；单次编辑上限 `MaxDocxEditTextUnits = 100,000`、`MaxDocxEditBlocks = 1,024`。
- **单元与集成测试**：
  - `modules/collaboration` 的 `docx` 包：13/13 通过（`wasm-gc` 与 `native`，纳入 Wave 2 汇总 55/55）。
  - `test-lab/tests/integration/p49-docx-collaboration.test.ts`：4/4 通过（纳入 P46–P52 集成总计 31/31、530 个 `expect()` 断言）。
- **Chromium E2E（Playwright，`test-lab/`）**：
  - `tests/browser/p49-docx-collaboration.spec.ts`：3/3 通过（37.3s）——双上下文 WS + `/collaboration.wasm`（`甲🍎乙` 批注锚定 `🍎` [1,3) 与回复 `rp-1`、插入 `X` 后保持 `甲X🍎乙`、代理对拆分拒绝、未开放 `header1` 拒绝、`docxEncodeStateVector`/`docxEncodeDiff` 往返、并发 `docxSplitParagraph(2)` + 组合/双向 `docxInsertText(0)` 一致收敛且 `canSave: true`）；真实 Chromium DOCX 编辑器批注范围 XPath 验证与建议删除拒绝/接受（635ms / 4.0s）；CDP `Input.imeSetComposition` 撤权与离线取消时 WS `TX`/`PRESENCE` 零预编辑文本泄漏（30.4s）。
  - 既有回归扩展通过：`docx-comments.spec.ts` 2/2、`docx-tracking.spec.ts` 4/4、`docx-cell-tracking.spec.ts` 2/2。
- **已知边界与未验证范围**：
  - `docx.wasm` 的 P10 修订编辑对包含批注范围标记的段落安全拒绝（`"This paragraph content requires tracked editing support"`）。
  - `test-lab` 默认随包字体覆盖 CJK（`甲苹果乙`），不含彩色 emoji `🍎` 字形；代理对 `🍎` 行为已通过 WS + `collaboration.wasm` 验证。
  - 非 Node 多语言绑定与真实多用户广域网延迟未测。
