# 测试说明

## 当前兼容证据入口

当前支持与缺口见[兼容性矩阵](compatibility.md)。固定构建的执行证据由私有 `cases/c0-current.json`、`cases/p14-current.json` 及所属阶段 case 维护；这些历史结果不代表当前工作树全量通过。

按[变更范围](testing-scope.md)选择足够检查。逐批结果保留在私有 `cases/history/`，不在本文件累加。

## 环境与入口

使用仓库固定的 Bun、MoonBit、Node 和私有依赖版本，安装说明见[开发文档](development.md)。`test-lab/` 是项目的私有测试资源目录，由[根 AGENTS.md](../../AGENTS.md)统一管理；目录内保留测试源码、输入、预期与执行工具。

| 入口 | 用途 |
| --- | --- |
| 根 `bun run check` / `build` / `api` | 静态检查、构建、API 输出；按变更需要选择 |
| 根 `bun run test` | 完整私有 loop；缺少私有 checkout 或任何阶段失败时，命令应失败 |
| 私有 `bun run test:unit` | 单元检查；局部修复可用 Bun runner 选择具体文件/用例 |
| 私有 `bun run test:corpus` | 输入与独立预期的完整性，不代表 SDK 支持 |
| 私有 `bun run test:browser` | Playwright Chromium；按受影响用例选择，需可用的目标产物 |
| 私有 `moon run --deny-warn tools/wasmoffice-p15-container.mbtx /absolute/new-output` | 需要已准备的根依赖和固定参考 Git 对象。核对 OOXML 容器、衍生损坏、格式查询和三项独立编辑 |
| 私有 `bun run test:p16-core` / `test:p16-pivot` | P16 Worker 命令与核心专项。透视命令接收固定 XLSX 候选清单 |
| 私有 `bun run test:p16-golden` | 接收固定 XLSX 候选清单。默认检验首波，`--all` 严检全库，`--qualify` 按完整通过数量和来源验收 |
| 私有 `bun run test:browser -- tests/browser/docx-p17-layout.spec.ts tests/browser/c0-docx-linked.spec.ts --reporter=list` | P17 CJK、分页表格、原生域、多边形绕排、锚点避让及真实链接文本框输入 |
| 私有 `moon run tools/p17-docx-perf.mbtx -- /absolute/baseline/docx.wasm /absolute/current/docx.wasm` | 使用同一固定 1024 段文档，交错测量中段和末段编辑。比较保存字节、布局与缓存计数 |
| 私有 `bun run browsers` | 仅安装锁定 Chromium；已有可用环境不重复安装 |

测试还需 `unzip`、`xmllint`、Poppler 26.12.0、HarfBuzz 14.4.0 和 qpdf 12.4.1。运行完整测试前，将这些版本加入 `PATH`。`unzip -l` 支持月日年与 ISO 日期输出。ZIP 全语料检查使用 30 秒预算，保留逐成员和 CRC 校验。

完整 loop 冻结源码、输入与预期，构建一次；MoonBit、安装后的 Node 包和生产 Worker 消费同次产物。`cases/suites.json` 管理必选用例与包内容。局部运行是对应范围的证据，不冒充完整运行。

局部 Chromium 检查使用 `bun run test:browser -- <spec-file> --grep '<case-name>' --reporter=list`，按需增加 JSON 报告器。默认完整报告器核对全部必选清单，会拒绝局部选择；它用于完整 loop，规则保持。局部结果只报告实际执行的用例和环境。

P15.3 PDF 验收使用 `tests/browser/p15-3-pdf-range.spec.ts` 和已安装的 Chrome。用例生成 300 页样本，测量首次绘制前的 Worker 区间读取量并逐页比对像素。qpdf 验证提示和保存结构，Poppler 校验页旋转与文字。另检查复杂页取消、编辑保护、输出预算及默认编辑器的本地文件路径。

P25 XLSX 稀疏大表与流式保存验收扩展 `tests/browser/p15-2-stream.spec.ts`、`tests/browser/p15-http-range.spec.ts`、`tests/browser/wasmoffice-p15-4-checkpoint.spec.ts` 和 `tests/browser/wasmoffice-p15-4-crash-replay.spec.ts`。在根目录完成 `bun run build` 后，于 `test-lab/` 使用 `WASMOFFICE_PW_SHARD_MODE=1 bunx playwright test <spec-files>`（或 `bun run test:browser -- <spec-files> --reporter=list`）在 Chrome/Chromium 执行，覆盖 5 万/10 万行压缩与存储远行回访、稀疏局部编辑与重算撤销重做、256 KiB 分块流式写回、固定版本 HTTP 取消、检查点与崩溃重放。

P37 原生 C 接口与 CLI 验收运行 `bun test tests/integration/p37-native-cli.test.ts`（需先完成 `bun run build:native` 与 `cargo build --release --manifest-path native/Cargo.toml`）。用例以 `gcc -std=c11 -Wall -Wextra -Werror` 编译并运行 `tests/native/c_consumer.c`，检查零长度/错误槽/超预算/50 次创建释放/并发字体隔离/64 位大偏移与中断写回，并校验 CLI 的 `version`、`inspect`、`extract`、`exec`、`convert`（全部 12 组支持组合、别名与覆盖拒绝、混合批处理）和与 `@wasmoffice/node` 的同字体交叉核对。

P38 Rust 宿主与 `tiny-skia` 原生绘制验收运行 `cargo test --manifest-path native/Cargo.toml`、`bun test tests/integration/p38-native-raster.test.ts` 与 `WASMOFFICE_PW_SHARD_MODE=1 bunx playwright test tests/browser/p38-native-raster-parity.spec.ts --reporter=list`。覆盖独立无 DOM Rust 消费工程往返、ODC2 25 项操作码、PNG/直通 RGBA 一致性、分块 `tile_size` 零差异、预算与严格字体负向控制，以及混排 DOCX、合并样式 XLSX、裁剪透明 PPTX、渐变软遮罩 PDF 在 Rust `tiny-skia`、P27 Node CPU 与 Chromium Canvas 之间的三方像素对比。

P17 原件专项使用 `tests/browser/docx-p17-originals.spec.ts`。用 `WASMOFFICE_P17_ORIGINALS` 指定按 SHA-256 命名的只读原件目录，然后用 `--reporter=list` 运行。该专项校验固定源身份、Word 原生属性、无关部件、精确历史及重开后 PDF。

测试过程自动化使用 `.mbtx`，TypeScript 用例使用 Bun/Playwright。私有 `cases/` 清单登记来源、许可、固定输入 hash、操作、独立预期、支持范围与验证状态。路径从私有仓库根目录解析：

- `cases/suites.json` 管理必选执行与归档内容；修改 MoonBit 用例时同步登记 overlay 和测试名称。
- `cases/compatibility.json` 索引兼容输入。
- `cases/catalog.json` 索引自建资产。

输入来源与许可要求见[语料管理](corpus.md)。准备好资产只证明输入可用，验证状态以实际执行结果为准。

## 证据与正确性

参考实现、兼容行为、测试设计与基准均优先使用 ONLYOFFICE core/sdkjs，其次使用 LibreOffice；Collabora 仅补充浏览器交互案例。参考冲突时，在声明的格式范围内优先采用 ONLYOFFICE，用户明确指定的行为除外。适配案例时保留许可、来源和独立预期；参考通过不代表完整 Microsoft Office 兼容。

已有 LibreOffice 基准保留真实来源，随对应功能变更按上述顺序补充或修正；不批量重采历史资产，也不把它们改标为 ONLYOFFICE 结果。

分别检查核心行为、真实浏览器 WasmGC 和文件输出。保存变更用独立 ZIP/XML 工具检查正文及非目标内容；布局/PDF 变更用固定字体、参考几何和 qpdf/Poppler。真实浏览器结论使用目标浏览器中的证据。

产品代码实现输入和格式驱动的通用规则，具体样本与预期放在测试中。保留断言强度；golden 和阈值变更依据独立证据。参考冲突先查真实文件、固定版本和上游规则，沿用用户已确定的选择。

记录输入、源码/工具版本、环境、命令和结果。成功退出且执行了目标用例才算通过；缺工具、零用例、超时和未执行都不是通过。旧失败保留原判断，不因后续修复改写。

P6 的定向功能、共享输出回归及参考应用重开见 [P6 检查依据](../implemented/p6-pptx-editing.md#足够检查与依据)和私有 `cases/p6-pptx.json`。它复用本节的文件与 Chromium 检查，不重做 P4/P5 全量验收，也不扩大历史系统输入法证据。

P7/P8 的五条 PDF 功能链与固定输入归私有 `cases/p7-p8-pdf.json`。执行 `tests/browser/pdf.spec.ts`、`pdf-interaction.spec.ts`，使用上述局部报告器；qpdf 检查结构、源压缩流、页树和字段/批注字典，Poppler 检查文字与 CropBox 裁剪后的选定像素。正向输入含 ONLYOFFICE 模板、LibreOffice 导出和独立构造的 PDF，产品 writer 不作为唯一预期。共享字体、绘制和 PDF 对象编码只重跑对应 DOCX 图片、XLSX 打印及 PPTX 图文/输入链；完整 loop 和性能专项仍不作为该阶段交付条件。

## 修复步骤

1. 读取私有 `.temp/runs/<id>/summary.md`、首个失败日志和对应 `failures/*.json`。
2. 确定输入、操作、预期和实际差异，区分产品、参考、数据和环境问题。
3. 使用记录的参数和安全环境配置，在新 attempt 复现，保留原有结果。
4. 修复共享规则，运行直接受影响的检查；两次尝试无新证据时重新判断路径。
5. 保留简短复现与首个失败，按本文件的范围规则选择后续检查。

重放使用新 attempt，保留旧结果。临时输出统一放在 `.temp/`；昂贵运行前检查根/私有合计容量，达到 20 GiB 停止新增。保留一个当前运行和一个必要基线，按已有授权清理任务自己的缓存。

## 负向验收

修改 runner、判定器或报告器时，选择对应错误预期、缺输入、超时或构建失败探针，确认失败可见且报告可读。普通产品修复验证对应产品行为；私有 `test:negative` 按判定器变更需要选择。

## 独立执行档

先在根目录按固定工具链执行 `bun run build`，然后在 `test-lab/` 执行质量命令。浏览器使用已安装的 Chrome。Office 参考固定为 ONLYOFFICE x2t 10.0.0.170 和 LibreOffice 26.8.1.1。Poppler 26.12.0 渲染 PDF，qpdf 12.4.1 独立验证 PDF 结构。报告记录检测到的版本和引擎摘要。用 `WASMOFFICE_QA_POPPLER` 指定 Poppler 的 bin 目录，用 `WASMOFFICE_QA_SOFFICE` 指定 LibreOffice 程序。当前参考进程离线模式使用 macOS 沙箱。

| 命令 | 检查与报告 |
| --- | --- |
| `bun run test:visual-diff -- --suite smoke` | 六种自建输入。检查局部像素、页边、缩略图或独立低分辨率打印、SDK PDF 与外部参考。HTML 并排展示页面，JSON 区分失败、未覆盖和参考分歧。 |
| `bun run test:chaos-edit -- --seed 731731` | 固定种子，检查编辑与撤销重做修订、源部件及故障恢复。外部引擎重新打开提交后的文件并验证文字、公式、几何或像素。 |
| `bun run test:perf-gate -- --suite smoke` | 交替测量固定编辑位置的大小输入。报告每次采样、P95、编辑与绘制 RPC、主线程 RGBA 上传、释放后的活动 bitmap，以及无关 React 提交。 |
| `bun run audit:corpus -- --dir /absolute/input --private` | 只读遍历本机语料。检查支持格式的容器、页面、工作表、缩略图、原格式保存和参考渲染。可用 `--no-reference` 仅运行 SDK 探针。 |

各命令在本机临时目录新建报告，打印该目录。用 `--report /absolute/report-dir` 指定父目录。私密报告父目录须位于仓库之外并仅向当前用户开放。以 `WASMOFFICE_TEST_PORT` 指定测试端口，编辑及性能命令还会使用相邻端口运行定向浏览器用例。

语料入口按容器和扩展名识别文件，不跟随符号链接。PPTX、PDF 使用浏览器 `File` 范围读取。DOCX、XLSX 和分隔文件经 SDK 字节入口打开。XLSX 网格检查可见与隐藏工作表，打印只映射可见工作表。CSV/TSV 保存为 XLSX，原文件字节相等不适用。不同参考页数记作映射未覆盖。报告保留参考分歧供复核，门禁失败和未覆盖返回非零退出码。

视觉和语料命令锁定八个测试字面：Arimo 常规、粗体、斜体和粗斜体，Carlito 常规和斜体，Tinos 常规，以及一个静态 Noto Sans SC 字面。SDK 用显式 `FontProfile`。ONLYOFFICE `x2t` 的 FontDir 与 AllFonts 只加载同一套字面。LibreOffice 在临时应用副本中用 CoreText 注册这套字面，macOS 沙箱屏蔽系统补充字体与用户字体目录。用 `WASMOFFICE_QA_LIBREOFFICE_APP` 指定应用路径。Poppler 使用独立的 `FONTCONFIG_FILE`。

OOXML 比较副本把受检查部件中的非主题显式字体名映射到锁定字体集，保留主题占位符。报告记录 `fontNormalized`。SDK 对原件单独检查 `save(0)` 无操作保存字节一致性。

每页用 `pdffonts` 和参考 PDF 的实际用字、嵌入或替代证据记录 `fontParity`，区分 `exact`、`normalized`、`unembedded-substituted` 与 `divergent`。Office 判定与 SDK 字形数解耦，SDK 如绘制了非锁定字面仍记为分歧。SDK 字形或语义位置与 Poppler 文字框用于划分 `textDiff` 和 `nonTextDiff`。两套参考都有可靠前景时，即使几何重合低或 `fontParity` 有分歧，SDK 的空白前景（包括文字丢失）与显著偏色仍可触发门禁。文字与其他图元重叠时，差异归因受掩膜范围限制。

私密模式不生成 HTML。仅保留随机盐化 ID、格式、数量、时间、技术码和数值指标。临时参考副本与图像在每份文档结束时删除。私密源文件、原始异常和页面内容不得随报告共享。

现有 `test:performance`、`test:native-performance`、`test:cpu-profile` 延后，只有功能被卡死或资源问题阻断时才选择最小诊断。保持已有输入、历史、队列、布局和 Canvas 安全上限及释放检查。

`test:explore`、`test:isolation`、`test:office-candidates` 和 `test:replay` 分别用于扩展探索、本地 Docker 隔离、参考输入准备和干净检出诊断。需要对应任务时再用，不作为日常功能开发的固定步骤。Docker 不挂载凭据、HOME 或 socket，不上传私有文件。未启用的 CI 模板不算运行证据。

## 干净检出复现

复现安装或打包问题时使用新 checkout 与固定私有 gitlink，按开发文档安装依赖。如实记录已有系统工具和本地 URL 覆盖。文档修改使用现有环境完成 diff 和一致性检查。

## 隐私与独立验收

所有第一方测试、输入、预期和详细报告保留在私有仓库；公开构建不依赖它们。本地可读 checkout 不属于盲测隔离。未经用户授权不上传、发布、提交或推送测试资产。

## 文档与证据索引

格式合同按[目录](formats.md)分为共享规则和四格式专题。测试用例选择归[检查范围](testing-scope.md)，逐批结果与原限制归私有 `cases/history/*.json` 的 `history` 字段，入口为 `cases/history/README.md`。历史记录不授予当前工作树资格。

兼容性文档的证据入口表读取私有 `cases/documentation.json` 和 `cases/ledger.json`。文件账本按 SHA-256 合并来源。C0 打开证据保留构建、环境和扫描指纹，其他历史清单先登记来源。功能与缺口归所属合同。

从 `test-lab/` 运行 `moon run tools/update-documentation.mbtx` 更新证据表。有原始 C0 扫描记录时，可运行 `moon run tools/update-compatibility-ledger.mbtx` 刷新文件账本。两条命令均接受 `--check`，使用[固定工具链](development.md)。生成过程只核对现有记录。
