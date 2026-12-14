# P15 单格式引擎收口、四格式区间流式读写与崩溃重放底座

状态为 P15.1 `implemented`，P15.2–P15.5 `planned`。现有 PPTX 区间替图和 PDF 区间只读见 [R3](implemented/r3-retained-scene-and-quality-gates.md)及[格式合同](references/formats.md)。

## 用户结果与范围

- 宿主按文件类型加载 SDK 引擎，用户只下载当前格式的 Wasm 和 Worker。
- 用户打开大文件后先得到可操作首屏。向后翻阅、跳到远处行或切换文档时，按当前目标读取并释放不再需要的资源。
- 在支持的编辑范围内，用户可以流式保存原格式或整稿输出。取消和失败均保留源文件与未保存修改。
- Worker 丢失或应用重新启动后，用户能恢复已提交的未保存编辑，再继续输入、撤销及保存。

## 代码归属

MoonBit 的 `modules/core` 管理档案区间、缓存预算与流式写出。`modules/formats` 中的各格式管理解析进度、对象身份、候选事务与安全写回。`modules/bridge` 交付缺区间、进度、修订和输出块。

`packages/wasm` 分发格式资产并复用编译结果。`packages/web-core` 与领域 Worker 调度缺区间、取消和有界缓存。宿主提供 `RangeSource`、输出目标和持久化接口。默认 Web 入口用 `Blob.slice()` 提供本地字节，远程源须验证 HTTP `206`、`Content-Range` 和输入版本。服务器忽略 Range 时，仅在整文件预算允许时继续。

## P15.1 单格式 Wasm 分发收口与构建兜底

已移除四合一 `engine.wasm` 与 `modules/bridge/src/all`。公开分发 `docx.wasm`、`xlsx.wasm`、`pptx.wasm` 和 `pdf.wasm`，并使用 `engineBuildIds` 标识各格式产物。公开示例和开发预览按格式加载同一构建的 Wasm 和 Worker。[开发说明](references/development.md#公开入口与共享加载)

构建在任一单格式产物超过 `16 MiB`（`16,777,216 B`）时失败。核心功能收口后再安排体积专项。验证构建、各单格式导入表、包消费和各格式间的缓存隔离。[无浏览器探针](p21-cross-host-runtime.md#p211-无浏览器核心独立性闭环)

## P15.2 DOCX 与 XLSX 按需读取和 OOXML 流式保存

- 沿用 PPTX 的 `open_reader(size, read_at, budget)` 与 Worker 缺区间重试。核心确定偏移并校验字节，Worker 合并相邻请求并丢弃旧会话结果。分别报告文档索引和目标页就绪。
- XLSX 先加载工作簿索引、共享资源和当前工作表。Deflate 条目内顺序解压并累计行块索引。视口请求远处行时报告索引进度，已索引行块按预算复用和淘汰。
- DOCX 先解析正文与分页依赖，再读可见页的图片和嵌入对象。发布相邻页布局供连续滚动，按页回收媒体与位图。换页和导出保留源几何与字体身份。
- DOCX、XLSX、PPTX 的输出按原条目复制未改压缩记录，流式写入改动条目与中央目录。最终校验成功后，宿主才提交输出并确认保存修订。PPTX 复用已交付的区间替图路径。
- 在 Chrome 的真实大文件验证冷首屏、末页或远处行、连续滚动、快速换文档及读取失败恢复。记录首屏读取量、首屏耗时、解压与缓存峰值。检查普通编辑、取消写出、未改资源一致、独立重开及整稿输出。

### 区间读取参考

以下入口对应本地 `references/pdfjs`、`references/pdfium`、`references/genoffice`、`references/univer`、`references/libreoffice-core`、`references/calamine` 和 `references/betteroffice`。

| 本地参考 | 源码行为 | 可复用的做法 |
| --- | --- | --- |
| PDF.js | 解析器报告缺失区间，管理器合并相邻请求并去重，补齐后重试。区间流仍分配与文件等长的数组。 | 复用缺区间协议与调度，缓存改用独立且可淘汰的字节块。[区间管理](https://github.com/mozilla/pdf.js/blob/24de17e81b3357b30ffd710ec080be00d65ac98d/src/core/chunked_stream.js#L25) · [缺数据重试](https://github.com/mozilla/pdf.js/blob/24de17e81b3357b30ffd710ec080be00d65ac98d/src/core/pdf_manager.js#L194) |
| PDFium | 宿主通过 `IsDataAvail` 告知已取得的字节，核心用 `AddSegment` 报告缺段。文档和页面各有可用性查询。 | 分别报告索引就绪与目标页就绪。[可用性接口](https://pdfium.googlesource.com/pdfium/+/a84323421e94f484faca52dd9d027934eba42ab8/public/fpdf_dataavail.h) |
| GenOffice | Sheets 用 Rust sidecar 顺序解压并解析工作表 XML，每 256 行写一个临时块。界面请求可见范围和缓冲区。遇到尚未索引的远处行时，sidecar 返回当前索引进度。Slides 路径先读整份 PPTX，再解包。 | 在 Wasm 中逐行解析，按需提供行块。浏览器先用有上限的内存缓存，需要保留更多已解析行时再加入临时存储。[Sheets 架构](https://github.com/genspark-ai/genoffice/blob/5eab98adc8d0ebf6ecea687e42400a791ef58d64/apps/sheets/docs/architecture.md#large-workbook-reads) · [范围请求](https://github.com/genspark-ai/genoffice/blob/5eab98adc8d0ebf6ecea687e42400a791ef58d64/apps/sheets/native/xlsx-engine/src/lib.rs#L713) · [Slides 解包](https://github.com/genspark-ai/genoffice/blob/5eab98adc8d0ebf6ecea687e42400a791ef58d64/packages/pptx-engine/src/zip.ts#L72) |
| Univer | 表格渲染器计算各视口的行列范围。服务端文件交换负责导入 Excel。 | 用可见行列驱动渲染与行块请求。[视口范围](https://github.com/dream-num/univer/blob/d61608dace76b0db299c552eb3d1dccf0f8986dc/packages/engine-render/src/components/sheets/sheet.render-skeleton.ts#L383) · [文件交换](https://docs.univer.ai/server/import-export) |
| LibreOffice | ZIP 条目可通过非缓冲流读取。 | 参考条目级有界流与解压进度。[条目流](https://github.com/LibreOffice/core/blob/2821d29a87b28785d74fa64d975465e4c99d4416/package/source/zipapi/XUnbufferedStream.cxx#L233) |
| Calamine | XLSX 工作表读取器逐步消费行数据。 | 对照共享字符串、行解析与迭代的边界。[工作表读取器](https://github.com/tafia/calamine/blob/0af05f4f6030351e3b8a999ea0810c8618368776/src/xlsx/mod.rs#L2505) |
| BetterOffice | DOCX 文件选择器读完整的 ArrayBuffer。检查的 XLSX Wasm 入口接收完整工作簿字节。 | 作为整文件打开路径的对照。[DOCX 文件选择器](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/docx/src/utils/readDocxFile.ts#L28) · [XLSX 工作簿入口](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/xlsx/src/wasm/loader.ts#L832) |

## P15.3 PDF 区间编辑、线性化与分批续跑

- 复用 `PdfRangeReader`，按页树、目标页与资源依赖补读。已交付只读会话支持翻页、选择文字和页面图像输出，原样保存受输出预算约束。[PDF 区间读取](references/formats/pdf.md#pdf-区间读取)
- 按线性化（Fast Web View）提示定位首页对象。提示缺失或失效时回退到普通区间解析。为复杂单页内容流保存可恢复的解析进度，在资源和操作预算内分批执行。
- 在完整校验对象图、签名、共享资源和权限后，允许支持的局部编辑分块写回。损坏索引的受控恢复用于阅读，完整性校验失败时返回保护诊断，延续脱敏的严格校验。
- 用线性化、非线性化和损坏提示样本比较首屏字节数、耗时和逐页呈现。验证中途取消、共享资源、签名保护、未修改对象、保存后独立重开及输出预算。

## P15.4 Worker 丢失后的重放和跨会话恢复

- 核心定义可确定性重放的命令及修订前置条件。日志绑定源身份、保存修订、引擎构建和必需资源，记录事务序号与有界检查点。
- 宿主保存已确认命令。Worker 异常退出时，从最近有效源或快照建立候选会话，并按确认边界重放。已落盘的序号只能应用一次。对提交状态不明的命令检查持久化确认，保持用户可见的未确认状态。
- 通过候选校验后再恢复编辑。源身份不符或日志受损时保留恢复材料，提供安全的原件或保存快照入口。宿主在持久化成功后推进保存屏障，并释放不再需要的日志。
- 故障注入覆盖提交前、提交后响应前和保存确认前丢失 Worker，以及跨会话恢复、日志损坏、过期修订、解码失败和取消手势。检查重复播放、精确历史、保存重开与再次编辑。

## P15.5 OOXML 容器与鲁棒性验收

1. **Calamine 边缘案例集（MIT）**
   - 入口：`references/calamine/tests/`。
   - 首批导入：
     - 字符串与编码：`inlineStr_cdata.xlsx`、`inlineStr_with_value.xlsx`、`empty_shared_string.xlsx`、`empty_shared_string_value.xlsx`、`non_monotonic_si.xlsx`、`rph.xlsx`、`has_x000D_.xlsx`、`has_x000D_inline.xlsx`、`encoded_entities.xlsx`、`whitespace_trim.xlsx`；
     - 命名空间与路径：`nonstandard-xml-ns-prefix.xlsx`、`table_with_absolute_paths.xlsx`、`minimal_package.xlsx`、`empty_s_attribute.xlsx`；
     - 共享公式与表：`issue_565_multi_axis_shared.xlsx`、`issue_567_absolute_shared.xlsx`、`shared_formula_reversed.xlsx`、`table-multiple.xlsx`、`table_with_insertrow_attribute.xlsx`、`pivots.xlsx`。
2. **Open-XML-SDK 官方复杂特性集（MIT）**
   - 入口：`references/Open-XML-SDK/test/DocumentFormat.OpenXml.Tests.Assets/assets/TestFiles/`。
   - 首批导入：
     - DOCX：`Complex01.docx`（847 KB 综合长文）、`complex2010.docx`、`Of16-01.docx` 至 `Of16-08.docx`、`Data-Bound-Content-Controls.docx`、`EmptyRelationshipElement.docx`、`mcdoc.docx`、`mcinleaf.docx`、`Notes.docx`、`svg.docx`；
     - PPTX：`Presentation.pptx`（1 MB 综合演示稿）、`o09_Performance_typical.pptx`（1.5 MB 性能与渲染基准）、`Algn_tab_TabAlignment.pptx`、`animation.pptx`、`mcppt.pptx`、`mediareference.pptx`；
     - XLSX：`Complex01.xlsx`、`excel14.xlsx`、`extlst.xlsx`、`missingcalcchainpart.xlsx`、`vmldrawingroot.xlsx`。
3. **Office Oxide & Anydoc 鲁棒性与保真边界（MIT / Apache-2.0）**
   - 入口：`references/office_oxide/tests/`（`test_robustness_and_safety.rs`、`test_allocation_budget.rs`、`test_docx_ir_fidelity.rs`、`test_pptx_package_fidelity.rs`）与 `references/anydoc/tests/robustness.rs`。
   - 方法：复用其畸形 ZIP/XML 构造模式与保存重开幂等性（Idempotence）断言，验证预算拒绝与错误恢复。

Calamine 中的公式与单元格语义另归 [P16](implemented/p16-xlsx-calculation-and-data-parity.md)。对上述输入验证有界打开、结构提取、损坏隔离、修改后的独立重开和反复保存的幂等性。输入超出预算时检查拒绝位置、旧会话完整性和资源释放。所有原件按内容和生产工具登记，衍生输入与源原件关联。[语料管理](references/corpus.md)
