# P28 结构化提取、遍历、搜索与定位

企业搜索和 AI 在服务端提取可引用内容，用户在浏览器跳到原文并高亮。

状态为 `implemented`（已随 `0.0.2` 发布至 npm 并经 Full CI `51152301749` 通过）。功能优先级 P0。依赖 [P25](p25-xlsx-sparse-streaming.md)、[P26](p26-unified-document-api.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#4](https://github.com/elliothux/wasmoffice/issues/4)、[#5](https://github.com/elliothux/wasmoffice/issues/5)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 调用合同

在 [Node](../../packages/node/src/index.ts) 的 `extractText`、`sheets`、`slides`、PDF 文本查询之外提供流式结构。保留原方法和格式类型。使用场景包括索引、审阅引用和数据导入。分词、向量库、排名、OCR、模型和外发策略归宿主。

```ts
import { openDocument } from "@wasmoffice/node";

const doc = await openDocument(input, { signal });
try {
  for await (const block of doc.blocks({ signal })) {
    await indexBlock(block.kind, block.text, block.location);
  }
  if (doc.format === "xlsx") {
    const [sheet] = await doc.sheets();
    if (sheet) for await (const batch of doc.rows({
      sheetId: sheet.id, range: "A1:M100000", sparse: true, batchSize: 256, signal,
    })) await ingest(batch);
  }
  for await (const hit of doc.searchText("合同", { limit: 50, signal })) {
    await indexReference(hit.location, hit.excerpt);
  }
} finally {
  await doc.close();
}
```

```ts
// In a mounted Web or React host for the same document version.
const result = await editor.reveal(reference.location, { highlight: true, signal });
if (result.status === "stale") await requestReindex();
```

## 位置与失效规则

`DocumentLocation` 为可序列化的判别联合。包含协议版本、格式、内容版本、视图策略与格式锚点。跨端只接受同一不可变文件版本。字节源可计算内容摘要。区间源可由宿主绑定已验证的不可变对象版本与范围读取条件。文件名、页码、URL、进程内 ID 或单独的修订号都不足以匹配。没有可靠版本时只发会话内位置，绑定会话与修订。

按内容版本、修订、权限、目标存在性逐项验证。编辑、撤销后修订变化、替换源或保存出新版本使旧定位失效。跨进程只能在未偏离该版本的会话使用。禁止按相似文本猜测。缩放、字体和重排只使缓存几何失效，按语义位置重算。返回 `revealed`、`stale`、`forbidden`、`unsupported` 或 `not-found`。拒绝时保持选区和活动页。编辑器只展示临时覆盖层，支持键盘跳转、读屏提示、Esc 清除与恢复焦点。

## 实施批次

### P28.1 游标与 DOCX

在 `modules/protocol` 定义块、批、命中、位置和结束原因。`modules/formats` 产出有序结构，`modules/layout` 负责坐标与命中，bridge 和 P21 生成查询与释放命令。`packages/node` 和四个 Web Worker 共用游标。逐批拉取，显式关闭，修订变化时作废。达到结果限制须区分截断与遍历完成。

复用 [正文树](../../modules/formats/src/docx/main-story-tree.mbt)与[修订投影](../../modules/formats/src/docx/revision-layout.mbt)。返回故事区、层级标题、段落、列表、表格行列与合并、内联 run、链接、图片替代文本、脚注和页眉页脚来源。默认最终显示正文，附属故事区按选项读取一次。锚点为部件、结构路径及块内 UTF-16 半开区间。重复页眉和分页表头不重复入索引。

### P28.2 工作表与演示稿

- XLSX 复用 [P25 行块](../../modules/formats/src/xlsx/row-blocks.mbt) 和当前修订覆盖值。按表、行、列稳定遍历已存储或已修改单元格。返回 A1、原类型值、公式、缓存值及状态、显示值、错误和合并主格。区分缺失、空字符串、零、假值与仅样式格。默认跳过缺失格，不按最大坐标分配矩阵。密集读取必须指定有界矩形。整行过大时按列段续读，标明续段。
- PPTX 按演示顺序遍历全部获准幻灯片，包含非活动页、组与子对象、文本段、表格、图片、图表、媒体、备注和继承来源。返回对象树、层叠、变换、资源引用与可提取文本。未知对象保留类型、位置和缺口。母版内容按来源去重。锚点使用页部件、对象路径和文字区间。只读遍历不激活页面、不改选择、不播放媒体。

### P28.3 PDF 与查找

接入 [PDF 选择](../../modules/formats/src/pdf/input-text-selection.mbt)。按页给出块、行、字形范围、原页四边形、CropBox、旋转与到显示坐标的矩阵。坐标以 PDF 用户空间表示，分栏顺序不确定时附诊断。无文字的扫描页返回明确原因。保护文件服从提取与复制权限。隐藏页、批注、备注和修订删除内容默认排除，显式申请且允许后再取。

同一遍历器上按块做字面搜索，支持大小写选项、跨 run 匹配和受限片段。维护规范化到原 UTF-16 与字素边界的映射。避免跨单元格、幻灯片或故事区拼接假命中。Web 根据锚点加载目标区间，重算几何后滚动和高亮。重复查找仅最后一次请求更新界面。

## 验收标准

- 从[原件矩阵](../references/compatibility.md)选 P17 跨 run 混排和嵌套表、P16 公式表、P19 分组图表与 P18 旋转多栏页。独立解包对照段落和对象清单，用 PDF 独立文本坐标及人工框核对高亮。Node 输出经 JSON 往返交给 Chromium，逐个检查目标、边界、计数、前后顺序和清除。对比非活动页遍历前后的活动页、选区、历史与保存内容。
- 在 P25 十万行样本和仅首尾两格的远行变体上，以 1、256 行分批，对照同一独立清单，无重漏。测试预算每批 256 行且编码后至多 1 MiB，单次查询 1,000 个命中，最多一批在途。超长单项拆分或明确超限。检查空范围、限额前后、跨批命中、慢读、提前退出与取消，释放游标且不扫描剩余区间。
- 覆盖同名异文件、编辑后跳转、篡改位置、受保护 PDF、扫描页、隐藏内容和缩放重排。旧位置不得跳错或泄露片段。读取过程中替换源或中断 Worker，只能返回已确认批次和明确中断状态。
- 扩展 P24 的外部 Node 工程与跨端用例。根目录 `bun run check:sdk`、`bun run build`，在 `test-lab/` 执行 `bun run test:browser -- tests/browser/p15-2-stream.spec.ts tests/browser/p24-cross-end-delivery.spec.ts --reporter=list`。记录原件标识、位置协议、读量、峰值及未覆盖对象。

## 工作树实现与本地验收（2026-12-22）

- **工作树实现**：
  - 实现四格式 MoonBit `extract-blocks.mbt` / `extract-rows.mbt`，以及协议/bridge 层 `extract*` 与 `search*Structured`。
  - 实现 `packages/node/src/{extract,extract-types}.ts`（拆分以保持在 1000 行内）、[reveal.ts](../../packages/web-core/src/reveal.ts) 与四格式 Web `reveal()`（`document-reveal.ts`、`spreadsheet-reveal.ts`、`presentation-reveal.ts`、`pdf-reveal.ts`），并在 `PdfViewer` 暴露 `reveal` 与 `setContentVersion`。
- **本地与 `test-lab/` 验收**：
  - Node 26.15.1 与 Bun 1.5.0 通过 P28.1–P28.5：四格式 `blocks()` 满足 `protocolVersion===1` 与 JSON 往返；XLSX `rows` 按 `batchSize: 1` 与 `256` 稀疏遍历并区分缺失、由 `=""` 产出的 `""`、`0` 与 `false`（无 range 的密集读取被拒绝）；`searchText` 验证 `limit: 1`、`matchCase`、空查询与不跨块命中；流中修改文档抛出 `stale-session`。
  - Chromium 验证 `reveal()` 渲染高亮覆盖层（`overlays: 1, boxes: 1`），按 `Escape` 清除（`overlays: 0, boxes: 0`）。
  - 私有 `test-lab/`（`elliothux/wasmoffice-test` @ `628e10c59f807f60be8432828a0fb165758307d2`，Playwright Chromium `153.0.8010.12`、`xmllint 20914`、`qpdf 11.9.0`、`pdftotext 24.02.0`、`ffmpeg`）通过：`p25-p29-sdk.test.ts` 中 P28 通过（`sample.docx` 含 2 处小写 `"the"` 匹配与 3 处忽略大小写匹配）；`p26-p30-unified-sdk.spec.ts` 跨端链路 `Node openDocument location -> reveal() -> Escape -> edit/save -> Node reopen`（经 `unzip` 与 `xmllint` 校验）通过。
- **正式发布与验收**：
  - 已随 `0.0.2` 发布至 npm（[Release SDK run `51158362102`](https://github.com/elliothux/wasmoffice/actions/runs/51158362102)，[Full CI run `51152301749`](https://github.com/elliothux/wasmoffice/actions/runs/51152301749) 1,613 条浏览器用例全绿）。
