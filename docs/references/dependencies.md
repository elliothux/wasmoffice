# Foundation 依赖与本地缺口

生产依赖用 `moon.mod` 固定精确版本，不使用根 `references/` 研究副本构建。MoonBit 标准库随工具链固定；下表列直接依赖，传递依赖由 Moon 固定版本解析。

构建使用固定 MoonBit 工具链附带的 `moon-wasm-opt`（Binaryen 125，Apache-2.0）优化唯一共享引擎；不增加运行时依赖或第二套引擎。

MoonBit 0.10.20 使用新配置格式。[依赖准备工具](../../tools/prepare-dependencies.mbtx)先用官方 `moonfmt` 转换固定 HarfBuzz 和 HTML 测试依赖 QuickCheck 0.14.0 的 JSON 配置，再核对并应用补丁。解析器可在首份旧配置处停止下载，工具最多完成两轮元数据迁移。颜色结构和调用方使用 `extendMode`。HarfBuzz 工作预算的序列化使用 `Json(Int)`，输出仍为整数。补丁按 SHA-256 校验，依赖版本和许可证沿用固定值。

| 固定 module | 用到的能力 / 许可 | 必要本地工作 |
| --- | --- | --- |
| [moonbit-community/html](https://mooncakes.io/docs/moonbit-community/html@0.2.1) 0.2.1 | HTML5 解析与容错；Apache-2.0 | 只用解析树，按元素和格式白名单生成原生正文片段；清除脚本/事件，禁止资源请求。QuickCheck 仅为上游测试依赖，不进入浏览器产物；不修改解析器源码 |
| [moonbit-community/cmark](https://mooncakes.io/docs/moonbit-community/cmark@0.4.12) 0.4.12 | CommonMark 解析；Apache-2.0 | Markdown 在 formats/docx 内转换为既有原生正文片段；不使用 HTML renderer 或浏览器 DOM。输入和树转换均有预算，无源码补丁 |
| [moonbit-community/flate](https://github.com/moonbit-community/flate) 0.8.5 | limited raw DEFLATE、CRC32；Apache-2.0 | archive 使用独立的有界 ZIP32/ZIP64 索引、缓存、CRC 校验和源记录复制，复用依赖的压缩与解压实现 |
| [Milky2018/xml](https://github.com/moonbit-community/xml-mbt) 0.5.0 | namespace-aware pull reader、source spans、escape；Apache-2.0 | xml 层拥有严格字节解码、禁 DTD、深度预算和文本源片段修改。该版将短 ASCII 的 UTF-16 声明按解码后字符串启发式拒绝；独立解析声明 pseudo-attributes，再以等长空白保留 offset，复用原 parser 验证正文。另补 NS1.0 的 PI target 冒号规则 |
| [moonbit-community/harfbuzz](https://github.com/moonbit-community/harfbuzz.mbt) 0.1.0 | OpenType shaping、glyf DrawFuncs；MoonBit 代码 Apache-2.0，上游附 Old MIT 等完整 notices | 该版 Face metrics getter 在目录准备后仍返回未加载值；直接复用 HeadTable::parse 取 upem。RTL buffer 输出逻辑顺序，核心按 BiDi run 输出视觉顺序。draw 不支持 CFF，入口明确拒绝而不回退成空白字形 |
| [moonbit-community/bidi](https://github.com/moonbit-community/tonyfettes-unicode) 0.5.2 | UAX #9，目标 Unicode 16.0.0；Apache-2.0 与 Unicode 数据许可 | 复用顺序/镜像 API；不重写 Unicode 表，不扩展到完整字素导航 |
| [moonbit-community/ucd](https://github.com/moonbit-community/ucd) 0.5.2 | Unicode 16.0.0 完整大小写与 General_Category；Apache-2.0 与 Unicode 数据许可 | P11 文本函数复用完整映射；DOCX 大写显示复用同一数据，按 Office 规则取首个大写字符；词尾 Sigma 所需属性差集来自固定 Unicode 数据，不另建字符数据库 |
| Milky2018/moon_cosmic 0.3.10 | 仅 unicode_linebreak 的断行与字素分段；Apache-2.0 与 Unicode 数据许可 | 复用换行位置和 Unicode 13.0.0 扩展字素，不使用其 editor、排版或字体 owner；断行的 Unicode 15 向量沿用上游 tailoring；字素单独检查完整 Unicode 13 的 602 条标准向量，不声明较新版本 |
| [Milky2018/moon_skrifa](https://github.com/moonbit-community/moon_skrifa) 0.2.0 | Fontations 的 MoonBit 移植。为屏幕字形提供轻度调整轮廓，使用 Apache-2.0 | 固定在 `modules/layout/moon.mod`。[补丁清单](../../tools/skrifa-patches/index.json)与[补丁](../../tools/skrifa-patches/tt-hint-engine.mbt.json)由 [prepare-dependencies.mbtx](../../tools/prepare-dependencies.mbtx) 应用，移除 `outline/tt_hint_engine.mbt` 的调试 `println` 调用，消除 `console:log` 宿主导入并保持五份 `.wasm` 可用空导入实例化 |
| moonbitlang/x 0.5.5 | SHA-256/SHA-512、Unicode 简单小写映射与字符分类；Apache-2.0 | 字体字节身份、构建补丁核验、P10 字面查找及 P11 工作表保护；复用固定字符数据 |
| moonbitlang/pdflite 0.3.8 | 严格 reader、源对象、内容/字体映射、序列化、字体子集；Apache-2.0，Typst subsetter 0.2.6 为 MIT OR Apache-2.0 | Office 输出复用 PositionedDocument；PDF 输入复用严格 reader 与源位置，编辑复用对象 writer |
| [shunge/image](https://github.com/buildliming/moonbit_image/tree/61a8c64c90231f41bfec6cad8cc7ffb7d95a7f53) 0.2.1 | 纯 MoonBit PNG 和 JPEG 解码；MIT，Copyright 2025 lws | DOCX 核心解码符合像素保真条件的 PNG。C0 补丁开放 JPEG baseline 四分量原始样本入口，PDF 核心负责 CMYK/YCCK、Decode、遮罩和预算 |

公开 Wasm 包分发项目 Apache LICENSE、完整 HarfBuzz、shunge/image 和 PDFium 的 NOTICE，以及 UNICODE-LICENSE。固定 Noto 字体、W3C XML 和 POI 测试材料仅保存在私有语料库，保留各自许可和来源；公开 SDK 不打包字体或 fixtures。

P1 使用 harfbuzz/bidi；P3 才因断行需要引入 moon_cosmic 的 unicode_linebreak。当前 `modules/layout/moon.mod` 固定 `moon_cosmic@0.3.10`、`moon_skrifa@0.2.0`、`moon_zeno@0.1.6`（Apache-2.0），传递依赖包含 moon_swash、moon_yazi、async 与已固定的 harfbuzz/x/flate。解析到 module 不代表全部子包进入浏览器产物；最终 imports 由实际 Wasm 检查。

C0 的 DOCX 存储元文件预览直接固定并复用已安装的 `Milky2018/moon_zeno@0.1.4`（Apache-2.0）。布局核心使用它的填充、描边和路径遮罩，沿既有字体轮廓生成有界 RGBA；格式层复用现有无损 PNG 编码。没有新增栅格器、字体提示解释器或 JPEG 编码器。预览范围与预算归[格式合同](formats/docx-content.md#docx-内嵌-ole-预览)。

P11 的大小写转换使用固定 ucd 0.5.2；MoonBit 字符串大小写仅覆盖 ASCII，已有简单映射也不能处理扩张。词尾 Sigma 的 Cased/Case_Ignorable 类别差集依据 [Unicode 16 DerivedCoreProperties](https://www.unicode.org/Public/16.0.0/ucd/DerivedCoreProperties.txt)，在文本大小写模块保留来源；许可随 Wasm NOTICE 与 UNICODE-LICENSE 分发。

固定宽度分列从 [Unicode 16 EastAsianWidth](https://www.unicode.org/Public/16.0.0/ucd/EastAsianWidth.txt) 的 W/F 及同版 DerivedCoreProperties 的 Default_Ignorable_Code_Point 合并得到 122/17 个区间，归 [`text-column-width.mbt`](../../modules/formats/src/xlsx/text-column-width.mbt)。保留 Unicode 2024 版权和现有 V3 许可，不新增依赖；字素仍复用上述固定版本的分段，不声明 Unicode 16 全字素覆盖。

P4 复用已安装的字素分段，没有新增生产依赖。formats module 显式引用已有 flate 0.8.5，只有 DOCX 私有 wbtest overlay 使用其 ZIP writer 构造独立输入，不进入生产 docx 包的 imports。输入生成不使用 SDK 的 archive/XML writer。

固定 HarfBuzz 的 GDEF API 只暴露 header/class/mark-set，没有 LigCaretList 读取方法。P4 的 [局部 reader](../../modules/layout/src/ligature.mbt) 仅补 coverage 和 caret 格式的预算内读取；轮廓点仍复用 `glyph_contour_point_for_origin`，不维护另一套字体解析或 shaping。格式规则与回退依据见 [DOCX 光标合同](formats/docx-editing.md#p4-当前编辑-api-切片)；上游提供相同能力后替换该 reader 并保留回归。

共享布局的选区区域由 SDK 构造。现有字体和 BiDi 依赖不提供 Writer 的段落 frame 区域，故复用已有区段和字形边界计算。跨页规则依据 [LibreOffice 首尾 frame](https://github.com/LibreOffice/core/blob/d401f2107ccab8f924a8e2df40f573aab7605b6f/sw/source/core/layout/trvlfrm.cxx#L2565-L2651)，原生采集方式参考其[选区句柄回归](https://github.com/LibreOffice/core/blob/d401f2107ccab8f924a8e2df40f573aab7605b6f/desktop/qa/desktop_lib/test_desktop_lib.cxx#L3270-L3305)。与 [ONLYOFFICE 视觉区段选区](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/word/Editor/Paragraph/draw-selection.js#L155-L197)交叉核对；通过范围限已登记同段输入，跨段和跨来源样式另验。此处未移植上游可执行代码或增加依赖；上游依赖提供相同区域合同后替换本地计算并保留回归。

P1 的私有 pdflite content/path 探针继续保留；P3 产品 writer 复用同一固定版本，不依赖探针产物或私有 checkout。授权 notices 随公开 Wasm 包分发，字体和 DOCX/参考 PDF 留在私有库，不捆绑进 SDK。没有 PDF/A 或任意 PDF 编辑承诺。

## pdflite 输入预算与源映射补丁

[P7](../implemented/p7-pdf-input.md)/[P8](../implemented/p8-pdf-operations.md)复用固定 0.3.8；没有新增生产依赖。来源为 office.mbt `2f08f3b8041d9098d258969fe3902b34585163cc` 下的 `pdflite/`，保留 Apache-2.0 与原版权。准备工具按[公开清单](../../tools/pdflite-patches/index.json)核对原始/结果 SHA-256，再应用固定行编辑；新 SDK 入口也登记结果身份。构建不依赖研究 checkout。

补丁覆盖词法/字节读取、对象深度、classic/xref stream 容量和修订链、流物化、Flate、TIFF/PNG Predictor、CMap/CID 展开与内容/宽度循环。SDK 同步操作共享预算，嵌套调用和依赖回退不重置耗尽状态。SDK 模式以外保留原入口策略。TIFF 解码补齐 1/2/4/8/16-bit 水平差分和完整行检查。

加载加密对象流前，SDK 检查支持的安全处理器、密码和复制及打印权限。V4/R4 的 RC4 和 AESV2 复用依赖已有解密实现，AESV2 另核对版本、密钥长度及认证事件。补丁归 [严格对象装载](../../tools/pdflite-patches/pdf_reader_classic_load.mbt.json)，文件行为归[PDF 合同](formats/pdf.md#pdf-输入与文档操作)。

xref 分流先跳过当前位置的合法空白，再区分普通表与对象流，与既有普通表解析入口一致。该修正让 PDFKit 的前置换行不再误入对象流解析；不扫描其他位置，非空白前缀仍拒绝。对应原件和错误前缀回归归 C0；行为依据为固定 ONLYOFFICE core 的 `PdfFile/lib/xpdf/XRef.cc`。

C0 复用同一依赖的 CCITT Group 3/4 解码，补齐正 K 的逐行一维/二维切换。行分配、像素填充、参考行搜索及游程累计扣除工作预算；SDK 解码限制列/行及总像素，解码前扣除输出字节。格式层按图像高度约束缺失结束标记的输入，并核对完整输出长度。原件、预算耗尽、尺寸不一致及截断回归归 C0；未实现损坏行恢复或无压缩传真扩展。补丁保留原 Apache-2.0 来源，准备工具核对固定原始/结果 hash。

C0 的 CFF1 入口复用依赖内的 read-fonts 0.39.2 移植，仅暴露有界字形路径读取。支持裸 CFF 和 OpenType 的 CFF 表。SDK 入口要求活动预算，字形指令按步计费；字符集反向查找不越过声明的字形数量。路径与坐标有上限，源重构权限保持独立。五项补丁覆盖入口、两处包导入、指令预算和字符集边界；已从上述固定原件重放并核对幂等结果。源码版权头和 Apache-2.0 许可保留，构建只使用公开补丁清单。

嵌入 Type1 继续复用上述 charstring 求值器，新增入口接收格式层已解密的字形和子程序。格式层读取二进制 FontFile，保留显式编码和 FontMatrix。已知 OtherSubr 的结果按 [ONLYOFFICE FreeType](https://github.com/ONLYOFFICE/core/blob/3250a848ee4ef20c2fb8c38dc86350ec579124b8/DesktopEditor/fontengine/freetype-2.10.4/src/psaux/t1decode.c#L876-L885)核对，未知 Type1 调用拒绝。另修正一维采样函数以实际分数位置插值，并补齐 [circlecopyrt 字形映射](https://github.com/ONLYOFFICE/core/blob/3250a848ee4ef20c2fb8c38dc86350ec579124b8/DesktopEditor/fontengine/fontconverter/FontFileEncodings.cpp#L1752)。入口、charstring、函数及符号表四项补丁已从固定原件重放，并核对幂等结果；没有新增依赖。Gray ICC 的相对色度依据同一 core 内 LittleCMS 的 `BuildGrayInputMatrixPipeline`；未复制上游执行代码。支持范围归[格式合同](formats/pdf.md#pdf-输入与文档操作)。

PDF 实数写入补丁保留 Double 最短往返表示的全部有效数字，上限 17 位；移除 12 位和极小数固定六位舍入；保存和历史预检使用实际展开长度并扣除工作预算。沿既有实现展开科学记数法，非有限值拒绝。源矩阵、极小样本及有限极值通过数值往返检查。原件页面旋转后的非目标对象继续按独立 qpdf 结果严格比较。补丁归 [`pdf_writer_real.mbt.json`](../../tools/pdflite-patches/pdf_writer_real.mbt.json)，原始源码与上述固定 checkout 一致，保留原许可。

内容流的普通十进制操作数按原生顺序逐位累加，依据 [ONLYOFFICE 数值读取](https://github.com/ONLYOFFICE/core/blob/3250a848ee4ef20c2fb8c38dc86350ec579124b8/PdfFile/lib/xpdf/Lexer.cc#L204-L225)。规则只作用于内容流，源对象词法及字典数值身份保持。普通数字直接转换，沿用既有字节扫描计费、整数范围与异常回退。补丁归 [`pdf_content_parse_entry.mbt.json`](../../tools/pdflite-patches/pdf_content_parse_entry.mbt.json)，按固定源码和结果 hash 重放。绘制器在取 PDF 设备栅格前保留命令矩阵精度，规则归[格式合同](formats/shared.md#字体资源与替代)。

竖排 CID 字距与绘制原点分别由 [`pdf_content_text_width.mbt.json`](../../tools/pdflite-patches/pdf_content_text_width.mbt.json) 和 [`pdf_content_text_layout.mbt.json`](../../tools/pdflite-patches/pdf_content_text_layout.mbt.json) 修正。水平宽度用于字形框，竖排推进和 `TJ` 沿纵轴计算。范围归 [PDF 合同](formats/pdf.md#pdf-输入与文档操作)。

字体入口区分可信 Unicode 和缺项，独立返回源编码字形名；PDF 符号字体使用嵌入 cmap，CID 子集可省略 cmap。源显示不塑形，重新生成字段外观才走现有文本框布局。会话使用自己的局部历史，清除依赖未使用的变更日志；关闭释放源表。上游固定版本覆盖这些缺口后删除对应补丁并保留定向回归。

## JPEG 解码

固定 shunge/image 0.2.1 的源码对应上述 revision。[清单](../../tools/image-patches/index.json)校验原始与修改后 SHA-256。PDF 的四分量入口保留原 IDCT 和分量顺序，调用前扣除编码字节、MCU 块数和输出面积预算。该入口仅接受基线扫描及 8 位量化表。

Office 的灰度和 YCbCr 路径沿用该依赖的标记、Huffman、重启和色度重建，使用 16 位定点颜色舍入。8×8 IDCT 的 MoonBit 移植取自固定 ONLYOFFICE core 随附的 IJG 算法。移植共用行列计算并扩大中间整数宽度。[原始许可](../../modules/formats/src/internal/image/LICENSE-IJG)、[IJG 变换源码](https://github.com/ONLYOFFICE/core/blob/3250a848ee4ef20c2fb8c38dc86350ec579124b8/DesktopEditor/cximage/jpeg/jidctint.c)。

CMYK 样本表与插值移植自 [PDFium 的 BSD 实现](https://github.com/chromium/pdfium/blob/a84323421e94f484faca52dd9d027934eba42ab8/core/fxge/dib/cfx_cmyk_to_srgb.cpp)，采用 ONLYOFFICE 读取器中的四维表插值方式。原始表身份写入生成文件，版权和完整条款随 Wasm NOTICE 分发。JPEG 补丁已从固定原始源码重放，并核对幂等结果；上游 76 项 baseline、43 项 progressive 定向回归通过。更多支持范围和原件结果归[格式合同](formats/pdf.md#pdf-输入与文档操作)与[测试说明](testing.md#当前兼容证据入口)。

JPX/JPEG2000 解码归格式层 MoonBit，不增加运行依赖、辅助 Wasm 或平台解码入口。独立样本由本机 OpenJPEG 2.5.4 生成，整页参考使用固定 PDF.js 6.4.299 官方包；两者只作私有验收参考，不进入公开构建。参考包保留 Apache-2.0 及随附 OpenJPEG 许可，来源、压缩包和实际资源 hash 归私有 `c0-jpx-pdfjs-reference.json` 与本地 reference 清单。支持边界归[格式合同](formats.md)。

## 私有 PDF 参考工具

私有 PDF 颜色与覆盖对照使用 Poppler `26.05.0`，原始源码包保留随附 GPL 许可。缓存范围补丁只为渐变缓存插值增加参数区间检查，超界时调用原函数。源码包、补丁、工具与动态库的 SHA-256 归私有 `c0-poppler-reference.json`，构建和四个字面控制归私有 `tools/c0-poppler-reference.mbtx`。它只作独立验收工具，不进入公开 SDK 构建。原工具及分歧保留；结果和命令归[测试说明](testing.md#当前兼容证据入口)。

## HarfBuzz GDEF 补丁

固定 0.1.0 的 `mark_glyph_set_contains` 把 MarkGlyphSets.coverageOffsets 按 16 位读取，合法组合附加符号输入因而报 `Layout(InvalidFormat)`。[OpenType GDEF](https://learn.microsoft.com/en-us/typography/opentype/spec/gdef#mark-glyph-sets-table) 要求 Offset32。公开 `tools/prepare-dependencies.mbtx` 的 GDEF 补丁只改数组边界/步长和读取函数两条语句，保留原版权头及 Apache 许可；不修改字体、不关闭 mark 特性、不复制整套引擎。

当前原始/修改后 SHA-256 与固定行编辑统一记录在[公开补丁清单](../../tools/harfbuzz-patches/index.json)及其逐文件记录中；记录同时包含下述修复和工作量限制。未知源文件拒绝构建。私有回归覆盖大于 65535 的 coverage offset、截断数组，以及固定 Noto 字体的实际 WasmGC 塑形/PDF 提取。上游固定版本修复此规则后，删除构建补丁，保留回归测试；不保留双路径。

## OpenType 查询读取精简

一次 `LayoutWork` 内最多复用 128 项成功的 Coverage/ClassDef 查询。键包含种类、offset 和 glyph；正引用提示必须指向同一不可变 `BytesView`，其他情况重算。命中仍扣除原查询工作量，错误不登记，不跨塑形调用。私有回归覆盖多源、截断、冷/暖预算、容量和释放；不新增公开 API 或依赖。上游提供等效能力后移除补丁。性能专项按[测试说明](testing.md#独立执行档)延后。

固定 0.1.0 的 [Coverage 循环](https://github.com/moonbit-community/harfbuzz.mbt/blob/143eb274d414145dd9ee4d402ad25b2085f220a1/src/ot/tables/coverage.mbt)和 [ClassDef 格式 2](https://github.com/moonbit-community/harfbuzz.mbt/blob/143eb274d414145dd9ee4d402ad25b2085f220a1/src/ot/tables/gpos.mbt)已检查完整数组，补丁复用这一边界检查，避免逐字段重复验证。

同一准备脚本在完整数组检查之后复用固定 MoonBit 标准库的 `BytesView::unsafe_read_uint16_be`，仅命中时读取 index/class value；目标字形小于范围起点时不读取终点。标准函数本身不查边界，安全前提由原有整表验证和 SDK 32 MiB 字体上限承担；保留线性顺序、无符号值、首次匹配、默认值与截断错误。不新增缓存、依赖、二分查找或另一套塑形。版权头和 notices 保留；未将原始 lookup 代码复制为 SDK 模块。该精简在上游固定版本覆盖后删除，私有回归保留。

当前身份见 [Coverage 补丁](../../tools/harfbuzz-patches/ot--tables--coverage.mbt.json)和 [GPOS 合并补丁](../../tools/harfbuzz-patches/ot--tables--gpos.mbt.json)。

这三个已校验扫描先以剩余预算限制记录数，再在命中或扫描结束前扣除相同数量。保留原工作上限、首次匹配、截断优先级和 sticky 耗尽；私有回归核对逐预算消耗。

准备脚本统一核对原始/修改后身份、有序非重叠行范围及修改后 hash；全部文件验证成功后才写入。已准备文件只验证身份，未知源码或不符预期的修改拒绝构建。补丁来自固定发布包；公开构建不依赖研究 checkout、私有测试库或生成器。详细历史测量留在私有记录，不构成当前功能门槛。

P4 实际原件发现固定 HarfBuzz 0.1.0 默认把 `frac/numr/dnom` 全局启用，使普通数字变成分母字形。[上游 HarfBuzz 14.4.0](https://github.com/harfbuzz/harfbuzz/blob/14.4.0/src/hb-ot-shape.cc#L322-L326) 为分数选择非全局 feature，按上下文掩码应用。SDK 暂用公开 Buffer feature setter 过滤这三个全局项，不修改依赖源码或增加另一套 shaper；自动分数排版未实现，未来固定上游正确实现上下文后应移除此限制。四字体 12 组独立 hb-shape 输出和原 52 行数字原件保留修复前后证据；现有 GDEF/查询成本补丁不变。

## 阿拉伯塑形与附着修复

显式 LTR 排版暴露了固定依赖的反向塑形缺口。现有 Arabic 补丁按原生方向塑形并恢复输出，保留字素内部顺序、行外上下文及原 sticky 工作上限；数字串不做方向反转。依据 [HarfBuzz 原生方向处理](https://github.com/harfbuzz/harfbuzz/blob/11.5.1/src/hb-ot-shape.cc#L549-L603)，主引擎入口另对照 [ONLYOFFICE core](https://github.com/ONLYOFFICE/core/blob/3250a848ee4ef20c2fb8c38dc86350ec579124b8/DesktopEditor/fontengine/TextShaper.cpp#L727-L744)。GPOS 原有后向查找不再越过未覆盖的最近基字，mark-to-base/ligature 跳过附加符号后停止；依据[最近基字与 coverage 检查](https://github.com/harfbuzz/harfbuzz/blob/11.5.1/src/OT/Layout/GPOS/MarkBasePosFormat1.hh#L108-L152)。五组独立原生向量包含附加符号、连字、混合数字和纯数字；原 44 组及直接/上下文附着回归保持。补丁沿用原许可证头和分发 NOTICE；固定上游覆盖这些缺口后移除本地修改。阶段验证范围见 [P4](../implemented/p4-docx-editing.md#验证依据与边界)，核心通过不代替安装包和浏览器证据。

行外连接上下文补丁复用原 Arabic 状态表，也更新 USE 分支的同一调用者。Buffer 只借用当前段落字符 view 和范围；非法范围先拒绝，clear 清除引用。按 [LibreOffice 的完整字符串与范围调用](https://github.com/LibreOffice/core/blob/1746b16a564f59fcaf8c5670bb292748408da54e/vcl/source/gdi/CommonSalLayout.cxx#L574-L606)保留行外信息，按 [HarfBuzz 五字符上下文上限](https://github.com/harfbuzz/harfbuzz/blob/14.4.0/src/hb-buffer.hh#L98-L103)与 [joining 状态更新](https://github.com/harfbuzz/harfbuzz/blob/14.4.0/src/hb-ot-shaper-arabic.cc#L276-L346)处理前后文。每个被检查字符扣除现有 sticky 工作预算，不把行外字符加入当前 glyph 或公开 SDK 数据。补丁不新增依赖或 SDK API；原版权头与 notices 保留。固定上游具备同等上下文输入和预算约束后删除对应补丁，保留独立原生及 HarfBuzz 回归。历史完整运行 `1791829124994` 为 344/344，17 组独立 HarfBuzz 向量及四组重复 LibreOffice 行几何通过；跨版本实际按键 3/3，4K 删除/恢复约减少 89%，原布局和保存保持。该结果不授予完整 P4、产品延迟预算或可靠峰值通过，详见[测试证据](testing.md)。

固定版本的阿拉伯分支只执行连接形态，没有执行已启用的 `ccmp/locl` 和后续 `rlig/calt/liga/clig`。准备补丁沿用原 GSUB 查表函数，在连接形态前后加入相应阶段；替换后的掩码继续传入下一阶段。GSUB 原有 cluster 传递规则先携带源索引，结束后恢复外部 cluster 与 Unicode，避免一对多替换清空整段 Unicode 属性。Hangul 仍使用的共享形态掩码函数保留。[上游阶段顺序](https://github.com/harfbuzz/harfbuzz/blob/14.4.0/src/hb-ot-shaper-arabic.cc#L251-L320)与固定 LibreOffice 的 HarfBuzz 调用是参考，不增加另一塑形器或按字体特判。

GPOS 在查表期间记录 mark-to-base、mark-to-ligature、mark-to-mark 的相对锚点和父索引，重复附着替换旧相对位置。全部查表后按前向父关系解析，使父字形稍后收到的位置和 advance 调整也生效；RTL 使用视觉原点间距。直接及上下文调用共用此路径。默认可忽略字符在末尾使用字体空格字形并归零 advance；字体没有空格映射时移除相应字形，原 Unicode 文本仍保留。行为参考[上游隐藏默认可忽略字符](https://github.com/harfbuzz/harfbuzz/blob/14.4.0/src/hb-ot-shape.cc#L768-L789)；ZWJ 的现有 `unsupported-emoji` 诊断没有取消。

当前身份见 [Arabic 补丁](../../tools/harfbuzz-patches/buffer--arabic.mbt.json)和 [Buffer 合并补丁](../../tools/harfbuzz-patches/buffer--buffer.mbt.json)。

GPOS 的合并补丁身份见上表；原版权头、Apache-2.0 及公开包 notices 保留。上游固定发布覆盖这些缺口后删除对应补丁并保留回归。两份原字体的 44 项独立向量、混排坐标、直接/上下文双向附着与截断检查见[测试记录](testing.md)。这些有限输入不证明任意字体的替换扩张资源上限或完整阿拉伯文字支持；现有资源上限归[格式合同](formats.md)，未覆盖的扩张与工作量边界不算已验证。

### GSUB 字形分配边界

固定依赖没有限制多重替换的中间数组。共享入口及直接/上下文扩张现检查 65536 项的绝对上限；未匹配的尾部也计入上限。检查在增加目标数组长度前执行，不截断输出。依赖返回 `LimitExceeded`，SDK 映射为既有 `limit-exceeded`；其他字体错误仍按原路径返回。所有 script 的现有 GSUB 调用共用该入口，不在每个特性阶段增加新的额度。

上限取 [HarfBuzz 的最小缓冲区限额](https://github.com/harfbuzz/harfbuzz/blob/14.4.0/src/hb-limits.hh#L29-L45)，本 SDK 不采用随输入增长的系数。极端字体的合法扩张也可能被明确拒绝。上游固定版本提供等效分配边界后删除补丁，保留边界与恢复回归；这项限制不等于查表工作量预算或任意字体的完整资源安全。

当前身份见 [Layout 合并补丁](../../tools/harfbuzz-patches/ot--tables--layout.mbt.json)和 [GSUB 合并补丁](../../tools/harfbuzz-patches/ot--tables--gsub.mbt.json)。

`layout.mbt` 的当前身份还包含两个特性选择入口的索引去重优化。原 `push_unique_int` 每次线性扫描已收集数组；现在按 FeatureList/LookupList 的数量分配局部布尔标记，结果数组继续保留首次出现顺序。无效索引仍忽略，两个不同索引即使指向相同 offset 也继续分别保留。标记长度各不超过 UInt16 表头数量，去重成本按表头数量与已遍历索引数线性增长；没有跨调用缓存、新依赖或 SDK API。固定上游尚无此优化；升级后须重新核对并删除等效补丁。16384 项、required feature、allowlist、指定特性、空表和截断回归的阶段范围见 [P4](../implemented/p4-docx-editing.md#验证依据与边界)。这一优化不限制所有特性表累计解析或 GSUB/GPOS 总工作量。

### 累计查表工作量

一次 `shape_paragraph` 调用的所有字体/script run 共用 67108864 单位的递减计数器。特性选择、GSUB/GPOS、Coverage/ClassDef、GDEF 过滤及嵌套查表的 Result 函数入口和循环迭代计一单位；批量数组初始化、辅助线性扫描及数组移位按处理长度预扣。耗尽状态保持失败，Indic/USE 等试探路径即使忽略中间错误，公共塑形出口仍返回 `WorkLimitExceeded`；SDK 转为 `limit-exceeded` 并回收本次新增轮廓。

字体表初次解析另用同限额。此计数器约束指定查表路径，不是整个文档操作的时间上限，也不覆盖全部字体解析、轮廓分配或进程峰值内存。极端但合法的字体也可能超限；SDK 不截断布局或增加可关闭该限制的公开选项。私有回归覆盖边界、跨阶段/跨 run 共享、完整派生字体和独立恢复字形；当前实际通过情况归[测试记录](testing.md)。固定上游具备等效约束后移除补丁。

## 默认 Web UI 依赖

`packages/ui` 单向依赖 Web 包；Web/Wasm 不引入 React。版本由根 `bun.lock` 固定，UI 包把 React/React DOM 声明为 `^19.0.0` peer、`@base-ui/react` 声明为 `^1.9.0`，根开发依赖锁定当前验证版本。

| 依赖 | 版本与用途 | 许可 |
| --- | --- | --- |
| React / React DOM | 19.3.1（peer `^19.0.0`）；UI 与挂载 | MIT |
| `@types/react` / `@types/react-dom` | 19.3.0；严格类型检查 | MIT |
| `@base-ui/react` | 1.9.0（依赖范围 `^1.9.0`）；Tabs、非模态 Menu、模态 Dialog 与 CSP provider | MIT |
| Tailwind CSS / `@tailwindcss/cli` | 4.3.3；构建 CSS，宿主不需要运行时 Tailwind | MIT |
| Vite / `@vitejs/plugin-react-swc` | 8.3.5 / 4.3.3；Bun 开发预览与 React Fast Refresh | MIT |
| `@tailwindcss/vite` / `@types/node` | 4.3.3 / 24.19.2；预览样式编译与配置类型 | MIT |

GenOffice 固定源码 `5eab98adc8d0ebf6ecea687e42400a791ef58d64` 的设计变量和功能区分组用于 UI。复用文件保留 Mainfunc 2026 版权与 Apache-2.0 来源。工具栏图标使用 Icon MCP 获取的内联 SVG。格式徽标与提示等点缀图标使用 Kubai Icons 0.5.1（MIT）的静态造型，以元素数据内联，不增加运行时依赖。来源见 [UI NOTICE](../../packages/ui/NOTICE)。

## 原生 Rust 宿主与绘制依赖

[P38](../implemented/p38-native-raster.md) 在独立 `native/` Cargo workspace（`edition = "2021"`）中固定版本，由 `native/Cargo.lock` 锁定，不影响公开 npm / WasmGC 构建。

| Crate | 锁定版本与用途 | 许可 |
| --- | --- | --- |
| `tiny-skia` / `tiny-skia-path` | `0.12.0`（`std`、`simd`、`png-format`）；ODC2 二进制场景矢量栅格化与 PNG 编码 | BSD-3-Clause |
| `png` | `0.18.1`；图像编码与解码校验 | MIT OR Apache-2.0 |
| `serde` / `serde_json` | `1.0.230` / `1.0.157`；协议请求、诊断报告与事务日志序列化 | MIT OR Apache-2.0 |
| `sha2` | `0.10.9`；源文档、输出与字体指纹 SHA-256 校验 | MIT OR Apache-2.0 |
| `libc` | `0.2.192`；C ABI 调用、线程与文件系统底层互操作 | MIT OR Apache-2.0 |

## 协作 CRDT 依赖

[P46](../implemented/p46-transaction-sync.md) 在可选模块 `modules/collaboration/moon.mod` 中固定 `bobzhang/yrs@0.1.7`（MIT，registry checksum `644a110c0d5c8ed6ac7215427f9c5152153a43a7f09967e2c3096d2acb6`）。该依赖仅进入独立的 `collaboration.wasm`（`0.42 MiB`），不链接进普通四格式引擎。`@wasmoffice/collaboration` 与 `@wasmoffice/collaboration-server` 均无第三方 npm 运行时依赖。
