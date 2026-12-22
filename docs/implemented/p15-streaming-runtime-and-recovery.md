# P15 单格式引擎收口、四格式区间流式读写与崩溃重放底座

P15 已完成单格式分发、四格式区间读写、恢复重放和首批 OOXML 容器验收。Chrome 验证了本地文件和 HTTP URL 打开、编辑及保存重开。PPTX 区间替图见 [R3](r3-retained-scene-and-quality-gates.md)。PDF 区间编辑见[格式合同](../references/formats/pdf.md#pdf-区间读取与编辑)。

## 用户结果与范围

- 宿主按文件类型加载 SDK 引擎，用户只下载当前格式的 Wasm 和 Worker。
- 用户打开大文件后先得到可操作首屏。向后翻阅、跳到远处行或切换文档时，按当前目标读取并释放不再需要的资源。
- 在支持的编辑范围内，用户可以流式保存原格式或整稿输出。取消和失败均保留源文件与未保存修改。
- Worker 丢失或应用重新启动后，用户能恢复已提交的未保存编辑，再继续输入、撤销及保存。

## 日常重负载验收

| 档位 | 样本 | 操作与通过条件 |
| --- | --- | --- |
| 日常重负载 | 约 30–60 页的图文演示稿，约 100–160 MiB。另测一页 5–10 张图、一张 1200–2400 万像素的压缩照片，以及一段实际编码的 720p 或 1080p 视频。 | 默认 Chrome 入口打开文档。检查可操作首屏、目标页像素、放映画面更新、一次编辑和原格式保存。独立检查输出和未改资源。 |
| 单项容量边界 | 单张图片的编码负载至 256 MiB，单段视频的编码负载至 2 GiB。分别采用其余内容较少的文档。 | 图片要显示，视频要播放及跳转。保存后独立重开，验证资源完整。用有效媒体验证目标内样本，并用精确字节数验证现行上限及目标上限相邻输入。 |
| 长文档与演示稿 | PPTX 200 页、PDF 300 页、DOCX 实际排版 500 页。各格式独立取样，页面内容可区分。 | 验证首屏、中间页、末页和反复往返。检查末页修改、原格式保存和新 Worker 重开。用独立工具核对页数、内容和修改。只读入口另查导航和原样保存。 |
| XLSX 大行数 | 单个工作表约 5–10 万已填充行。 | 验证首屏、靠后行、局部编辑和独立重开。 |
| XLSX 多表切换 | 同一工作簿至少 50 个已填充工作表、100 个具名 Excel 结构化表。 | 检查邻近和远处工作表的首次切换、回访、快速连续切换及最终活动表。核对同页和跨页表格的名称及可见数据。修改后回访、保存并重开，独立核对工作表和表格关系以及单元格归属。 |
| 超限与故障 | 超出运行预算、读取失败或用户取消。大体积负向输入可用稀疏文件或按需区间。 | 报告拒绝阶段和实际原因，保留原会话与未保存修改，并检查后续编辑可用。 |

256 MiB 和 2 GiB 是单资源的 P15 验收目标（分别为 268,435,456 B 和 2,147,483,648 B）。ZIP 条目大小、整份文档大小和像素预算分别计量。PPTX 图片及内存音视频输入上限为 256 MiB。更大的音视频使用本地文件，单资源与累计各 2 GiB，最多 64 项。默认整字节打开上限为 32 MiB。区间打开的文件上限为 8 GiB。默认 PPTX 会话的单条目、累计解码和输出预算分别为 2 GiB、8 GiB 和 8 GiB。内存解压仍拒绝超过 256 MiB 的条目。显式宿主预算可以更严格。

Chrome 已从本地文件插入并显示 256 MiB JPEG。Chrome 也已插入 2 GiB MP4，放映时播放并跳转至 0.45 秒。两种文件多 1 B 时均在插入前被拒绝，并保留修订与未保存编辑。视频的原生保存对话框取消后可重试。两份保存稿由 Python `zipfile` 独立复开，图片与视频存储条目的摘要均与各自原文件一致。

Chrome 已验证 PPTX 200 页、PDF 300 页和 DOCX 实际排版 500 页的往返导航、末页修改与保存重开，独立工具已核对页数和修改。XLSX 已验证 50 张工作表和 100 个结构化表、相距约 187–189 ms 的真实点击、两处编辑及保存重开。15 ms 脚本压力测试中，忙时禁用的按钮未派发点击，末次请求未生效。

冷首屏、目标页、首帧、保存分别计时。工作表首次切换与回访分别记录次数、P50、P95 和最大值。记录编码大小、ZIP 条目存储大小、像素或视频时长、读取量和可观测内存及其测量范围。只走大小预检、出现占位或受到预算拒绝时，逐项记录该结果。页数、行数和表格数量是验收样本规模。复用现有语料核查较大文档，避免把多个边界叠在一个样本。

## 代码归属

MoonBit 的 `modules/core` 管理档案区间、缓存预算与流式写出。`modules/formats` 中的各格式管理解析进度、对象身份、候选事务与安全写回。`modules/bridge` 交付缺区间、进度、修订和输出块。

`packages/wasm` 分发格式资产、复用编译结果并校验 HTTP 区间。`packages/web-core` 与领域 Worker 调度补读、取消和有界缓存。宿主提供稳定的 `RangeSource`、输出目标和持久化接口。默认 Web 入口使用 `Blob.slice()` 读取本地文件，使用固定版本的 HTTP 请求读取 URL。[远程文档合同](../references/sdk.md#remote-documents-over-http)

## P15.1 单格式 Wasm 分发收口与构建兜底

已移除四合一 `engine.wasm` 与 `modules/bridge/src/all`。公开分发 `docx.wasm`、`xlsx.wasm`、`pptx.wasm` 和 `pdf.wasm`，并使用 `engineBuildIds` 标识各格式产物。公开示例和开发预览按格式加载同一构建的 Wasm 和 Worker。[开发说明](../references/development.md#公开入口与共享加载)

构建在任一单格式产物超过 `16 MiB`（`16,777,216 B`）时失败。核心功能收口后再安排体积专项。验证构建、各单格式导入表、包消费和各格式间的缓存隔离。[无浏览器探针](r2-architecture-and-performance.md#无浏览器核心验证)

## P15.2 DOCX 与 XLSX 按需读取和 OOXML 流式保存

- 沿用 PPTX 的 `open_reader(size, read_at, budget)` 与 Worker 缺区间重试。核心确定偏移并校验字节，Worker 合并相邻请求并丢弃旧会话结果。分别报告文档索引和目标页就绪。
- XLSX 先加载工作簿索引、共享资源和当前工作表。Deflate 条目内顺序解压并累计行块索引。视口请求远处行时报告索引进度，已索引行块按预算复用和淘汰。
- DOCX 先解析正文与分页依赖，再读可见页的图片和嵌入对象。发布相邻页布局供连续滚动，按页回收媒体与位图。换页和导出保留源几何与字体身份。
- DOCX、XLSX、PPTX 的输出按原条目复制未改压缩记录，流式写入改动条目与中央目录。最终校验成功后，宿主才提交输出并确认保存修订。PPTX 复用已交付的区间替图路径。
- 在 Chrome 的真实大文件验证冷首屏、末页或远处行、连续滚动、快速换文档及读取失败恢复。记录首屏读取量、首屏耗时、解压与缓存峰值。检查普通编辑、取消写出、未改资源一致、独立重开及整稿输出。

### 已交付

DOCX 与 XLSX 使用 `fileBudget*` 和 `start/index/target*Reader`。索引结果表示 ZIP、OPC 和正文或工作簿结构已经打开。目标页或目标行由下一次命令返回普通查询。小型本地文件和加密 DOCX 使用整字节打开。区间预算与缓存见[共享格式合同](../references/formats/shared.md#ooxml-按区间读取)。

XLSX 当前工作表按 256 行分块顺序解压。块还没到目标行时返回 `row-index-required`：`part` 是已索引行数，`offset` 是目标行。1 MiB 行块缓存会淘汰离目标最远的块，但保留最后一块。被淘汰的行会在下次请求时从头重读。编辑或保存前读完整张表；未完成的表不作为替换条目写回。占位表不参与计算，整表完成后再计算。后续大表远行恢复点、稀疏局部编辑与分块合并写回见 [P25](p25-xlsx-sparse-streaming.md)。

流式保存使用 `begin*Stream`、`pull*Stream` 和 `cancel*Stream`。每次最多写出 256 KiB。偏移用十进制文本。宿主收到 `validated` 后才提交文件。取消和失败会放弃本次写入，保留源文件与会话修订。未改包按原始字节复制。改写条目时，其大小和本地头偏移必须小于 ZIP32 保留值 `0xFFFFFFFF`。尾记录在 ZIP32 计数、目录大小或目录偏移达到保留值时使用 ZIP64，同时受归档条目数量预算约束。单个 2 GiB 存储条目可使用 ZIP32 条目头。`Package::save` 和 `Package::start_save` 在输出超过 2,147,483,647 B 时拒绝。`Session::start_stream_save` 提供流式输出。加密 DOCX 不能区间打开，保存仍返回原来的加密字节。

默认浏览器 PPTX 保存将常规小包作为下载交付。含文件媒体或超过内存保存门槛的包通过 Chrome 的文件选择器直接写入，宿主也可在 `onSave` 中消费输出流。保存成功以目标文件写入完成为准。

同一份 50,000 行合成 XLSX（2,519,871 字节，每行一个数字单元格）在 Bun 的 Worker 区间会话上测过。整字节打开 697 ms。区间打开第 32 行读取 524,760 字节、94 ms。第 50,000 行读取 2,519,871 字节、515 ms。同一轮读取复用了仍在缓存内的合并窗口。

Chrome 默认 SDK 示例对 DOCX、XLSX、PPTX 和 PDF 直接传入 `File`。37,123,058 字节的工作簿（50,000 行加 33 MiB 未引用媒体）走区间打开：首屏 877 ms，跳到 A50000 为 25 ms。取消一次编辑后写入 42。保存后未改媒体逐字节一致，A1 与 A49999 保留。损坏文件 120 ms 失败，原文件 320 ms 重开。34,642,766 字节、500 页加 33 MiB 未引用媒体的 DOCX：首屏 876 ms，连续滚动 313 ms，末页 23 ms。换到这份文档 357 ms。小于保留预算的加密 DOCX 用密码整字节打开。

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

- `PdfRangeReader` 按页树、目标页与资源依赖补读。支持翻页、选择文字、页面图像输出，以及原格式分块保存。[PDF 区间读取与编辑](../references/formats/pdf.md#pdf-区间读取与编辑)
- Fast Web View 首页提示经索引和实际页对象核对后用于读取首页区间。缺失或损坏的提示回退普通区间解析。复杂内容流按最长 8192 个词法单元分批解析，保存游标与剩余预算。
- 首次旋转前分批校验对象图、页面归属、签名、权限和内容流。旋转仅更新目标页字典，保存每块最多 256 KiB，共享资源与原文件字节保留。损坏索引的受控恢复用于阅读。源完整性校验失败时保护编辑，物理脱敏仍使用独立清理流程。
- Chrome 对三份本地 300 页样本逐页比对画布像素与文字。普通、线性化及坏提示样本的首屏实际 Worker Blob 读取分别为 496,766、504,845、504,351 B，耗时 151.2、108.0、103.4 ms。全页树仍用于导航。线性化提示定位首页并预读首页区间。这组样本中读量主要来自页树。
- 默认编辑器打开 76,470,056 B 的本地 PDF。往返第 150、300、1、300 页后旋转末页并分块保存为 76,470,242 B。保存前缀等于原件，共享对象逐一比较。qpdf 与 Poppler 独立核对输出结构、末页旋转和文字。Chrome 验证取消后续跑、撤销与重做，并覆盖签名、权限、损坏索引、错误对象代数、脱敏和输出预算。

## P15.4 Worker 丢失后的重放和跨会话恢复

- MoonBit 校验事务序号和当前修订。宿主将文档源、引擎构建、打开参数和字体资源绑定到 IndexedDB 日志，记录保存屏障。日志上限为 16,384 个事务、4 GiB 数据，浏览器配额独立生效。
- Worker 的提交回执独立于编辑响应。编辑前登记待确认状态，收到回执后用严格持久化事务更新日志。恢复从原件建立候选 Worker，检查每步修订及最后确认点，再替换当前 Worker。没有确认回执的编辑在界面标为未确认。
- 保存时累计至少 64 个新事务则尝试打包已保存前缀，并去重完全相同的资源。新 Worker 从原件验证预算内的检查点后，单个 IndexedDB 事务提交检查点、保存屏障和旧记录删除。打包超出预算时保留现有日志并更新保存屏障。事务中止保留前一个检查点、保存修订和尾日志。
- 压缩检查点保留重建精确撤销与重做的命令。恢复成本随累计事务增长，上限为 16,384 个重放事务，检查点解压元数据上限为 32 MiB。4 GiB 有效载荷包括去重资源及尾日志；最多另外保留一份有格式输出预算的保存副本。预算用尽时可保存最后确认修订，再以新文档键打开副本继续编辑。验证失败可另存已验证的副本或原件。
- 验收覆盖提交前、提交后响应前、保存确认前、重新打开、日志损坏、过期修订、响应解码和取消输入。公共接入见 [SDK 合同](../references/sdk.md#worker-丢失与跨会话恢复)。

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

Calamine 中的公式与单元格语义另归 [P16](p16-xlsx-calculation-and-data-parity.md)。语料使用固定 Git 对象、SHA-256、许可和生产工具元数据登记，衍生输入关联原件身份。[语料管理](../references/corpus.md)

47 份原件均通过 ZIP 索引。45 份通过 OPC 打开、主部件读取、改写后原包复开、重复流式保存和独立 `unzip` 校验。`empty_s_attribute.xlsx` 的 `xl/.DS_Store` 缺少类型，`missingcalcchainpart.xlsx` 的工作簿拥有悬空关系，均在 OPC 打开阶段拒绝。有界损坏探针覆盖截断 ZIP、截断 XML、大小写碰撞、短读、输入和输出预算、条目预算、XML 深度、取消和关闭后的读取。

独立生成的 ZIP64 DOCX 经区间打开、编辑、流式保存和重开。该输入验证 libarchive 4.5 版本号下的小条目 64 位数据描述符，与大附件验收中实际写入的 2 GiB 视频互补。[共享格式合同](../references/formats/shared.md#文件-profile-与保真)

43 份原件完成格式查询。另有两份通过容器层但在格式打开时拒绝：Calamine `nonstandard-xml-ns-prefix.xlsx` 的样式单元格式未识别，Open-XML-SDK `Algn_tab_TabAlignment.pptx` 使用暂不支持的 Strict PPTX。DOCX 背景色、XLSX 数值单元格和 PPTX 幻灯片隐藏状态各完成一项编辑、失败隔离及独立 XML 核对。文件级结构核对覆盖 DOCX 正文根、XLSX 工作表数量及 PPTX 幻灯片数量。验收通过范围见[测试说明](../references/testing.md#环境与入口)。

## HTTP 区间与首屏实测

四格式 SDK 接收 `{ name, url }`。每次补读校验源版本和精确范围。候选读取失败或取消时，旧会话及未保存编辑仍可用。Worker 丢失后在固定版本上重放确认日志。保存沿用各格式输出路径。[HTTP 合同](../references/sdk.md#remote-documents-over-http)

2026-12-20 在 Chrome `159.0.8154.108` 用独立本地 HTTP 服务和真实 SDK 入口测试合成样本。首屏从挂载开始计时，包含 Worker 启动、探测、文档打开和首次显示。源读取量为 Worker 收到的文档有效载荷，单字节宿主探测和 HTTP 开销另计。

| 格式 | 文件 B | 挂载 ms | Worker 源 B | Worker 区间缓存峰值 B | Wasm 补读峰值 B | Wasm 条目缓存峰值 B | 解压缓冲峰值 B |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| DOCX | 34,616,364 | 298.4 | 262,478 | 262,478 | 2,683 | 42,104 | 82,202 |
| XLSX | 34,998,771 | 259.0 | 646,599 | 646,599 | 382,901 | 2,930 | 4,509,480 |
| PPTX | 34,648,143 | 236.2 | 266,716 | 266,716 | 10,862 | 84,862 | 25,892 |
| PDF | 35,185,341 | 419.9 | 307,458 | — | — | — | — |

缓存和解压峰值按各自字节缓冲追踪。计量排除模型、浏览器网络、画布和进程内存。各列峰值可能发生在不同时间。PDF 本轮记录读取量，300 页本地基线见 P15.3。

Chrome 通过四格式的版本拒绝、网络取消、旧会话保留、Worker 恢复及编辑保存重开，并通过 HTTP 响应异常和预算内 `200` 回退检查。PPTX 验证保存时检测源版本变化、取消等待中的请求、再重试保存。`unzip` 校验三个 OOXML 保存稿并核对原资源与编辑，qpdf 和 Poppler 独立核对 PDF 结构、原件前缀与页面旋转。
