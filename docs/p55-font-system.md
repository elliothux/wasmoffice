# P55 字体发现、加载、排版与渲染系统重构

状态：`planned`（待冻结五项核心合同后进入 F1）
功能优先级：`P0 / P1`
日期：`2026-12-26`

## 1. 概述、用户结果与 Day-One 原则

本方案按 Day-One 标准重构 WasmOffice 的字体发现、双清单协议、按需加载、跨语言 ABI、排版匹配、彩色字形渲染与 PDF 嵌入体系。项目尚无外部生产用户，本次重构一次性替换旧的推式 `profile` 链路与混合产物清单，不保留旧 API、旧配置或旧清单兼容层（文档格式本身的兼容性保持）。

下文严格区分**源码已核实事实**、**固定依赖已知缺陷**、**设计预算（待实测校准）**与**待实现目标**。

### 1.1 用户结果

- **浏览器 / SaaS 嵌入方**：首屏用已缓存或随包兜底字体立即可见，文档命中的官方或第三方字体包按需拉取，完成后无闪烁增量重排。
- **Node.js 服务端 / CI**：显式禁用宿主机系统字体，仅使用文档内嵌字体与锁定摘要的字体包，在同一引擎、字体字节、解码器、实例、渲染器与 DPI 条件下获得可复现的布局与输出。
- **DSH / Electron 桌面宿主**：在用户显式授权且仅限 owner 的受鉴权桥接下，按需读取本机系统字体（含 `.ttf`、`.ttc`、`.otf`），同时支持官方包与企业字体包。
- **Native CLI / C ABI / 多语言绑定**：Rust、Python、Go、Java、.NET、Dart、Swift 与 TS 共用 MoonBit 核心的清单校验、字体头解析、匹配回退、预算淘汰与权限计算；各宿主只写薄 I/O 适配层。
- **全场景稳定性**：`interactive` 模式下单个缺失字形（如无彩色字体时的 `😀`）退化为 `.notdef` 占位并上报去重诊断，不阻塞整份文档打开和编辑；`strict` 模式下对缺字、未授权替代或受限嵌入确定性失败。

### 1.2 六条设计铁律

1. **目录先行、字节按需**：宿主先提供轻量 `FontCatalog`；MoonBit 核心返回 `complete | pending | error`，由宿主在业务队列外执行 I/O 后显式 `supply` 与 `resume`。
2. **逻辑归 MoonBit，I/O 归宿主**：`fonts.manifest.json` 校验与合并、字体二进制头与位图元数据解析、匹配回退、预算淘汰、权限计算与诊断全部归 MoonBit；宿主只做文件/区间/网络 I/O、OS 扫描、鉴权、缓存和可插拔解压。
3. **同协议、独立信任锚点**：所有字体包共用 `fonts.manifest.json`（v1）；信任等级由核心依据可信配置与实际摘要计算，外部来源禁止自称 `verified`。
4. **渲染与 PDF 嵌入解耦，权限不可降级**：渲染不被 PDF 二次贝塞尔子集器倒灌阻塞；权限按 `OS/2` 版本与原始 `fsTypeRaw` 位计算有效交集，不通过转曲、截图或重新编码绕过许可限制。
5. **先冻结五项核心合同，再启动 F1**：正式删除旧 `profile` 链路前，先冻结字体身份与授权、内存所有权、Pull 事务生命周期、格式边界、输出合同。
6. **一次迁移完所有端**：F1 删除旧接口时同步迁移 `tools/gen-sdk`、`ffi-wasm`、`ffi-native/capi`、CLI、Rust 宿主、全部 6 门语言绑定、最小 `@wasmoffice/fonts`、`examples/`、`apps/website/` 与测试。

---

## 2. 现状基线、已核实缺口与依赖能力矩阵

### 2.1 已有基础（迁移时必须保留的语义）

- [font-profile.mbt](../modules/layout/src/font-profile.mbt#L33-L49) 已支持精确键及 `*|bold`、`*|italic`、`*|bold|italic`、`*` 通配回退；L7–L28 已实现基于 ONLYOFFICE `FontManager.cpp` / `States.cpp` 的合成粗体描边公式 `upem * 0.343 / 12`（不含合成斜体），覆盖正文、编号、字段、引导符与元文件文字。
- [connection.ts](../packages/web-core/src/connection.ts#L65-L79) 已使用异步 `registerFonts`；[assets.ts](../packages/wasm/src/assets.ts#L723-L755) 已支持按 `fontIdentities` 过滤随包字体；[worker-thread.ts](../packages/node/src/worker-thread.ts#L295-L320) 已具备按操作触发的随包字体加载。
- DOCX 已解析槽位与主题字体（[font-slots.mbt](../modules/formats/src/docx/font-slots.mbt#L16-L238)、[theme.mbt](../modules/formats/src/docx/theme.mbt#L127-L146)）；PPTX 已有 `+mj-*`/`+mn-*` 处理（[text-read.mbt](../modules/formats/src/pptx/text-read.mbt#L68-L99)）；XLSX 已有 `name`/`rFont`/`scheme`/`charset`（[styles.mbt](../modules/formats/src/xlsx/styles.mbt#L155-L200)）。
- [glyph.mbt](../modules/layout/src/glyph.mbt#L79-L119) 与 PPTX 渲染路径已存在有限缺字降级；[shape.mbt](../modules/layout/src/shape.mbt#L153-L158) 已计算 UAX #29 字素簇。
- 普通 PDF 导出复用 `wasmoffice/pdflite@0.3.8` 的 `subsetter`（[fonts.mbt](../modules/formats/src/pdf/fonts.mbt#L80-L87)），与脱敏重建路径 [font-clean.mbt](../modules/formats/src/pdf/font-clean.mbt#L2-L5) 分离。

### 2.2 已核实的结构性缺口与固定依赖缺陷

| 缺口 / 缺陷 | 证据位置 | 影响 |
| --- | --- | --- |
| 缺少统一按需调度与弹性预算 | [font.mbt](../modules/layout/src/font.mbt#L2-L5)、[font-cache.mbt](../modules/layout/src/font-cache.mbt#L27-L31)、[assets-config.ts](../packages/wasm/src/assets-config.ts#L5-L7) | 硬编码 `FontFaceCount = 8`（内嵌 `32`）、`FontInputBytes = 32 MiB`、前端 `64 / 64 MiB`，无法承载多字重中英混排且易缓存抖动。 |
| **HarfBuzz TTC 表偏移计算错误** | `.mooncakes/wasmoffice/harfbuzz/src/sfnt/sfnt.mbt:139-149` | 计算为 `base + table_offset`，违背 [OpenType TTC 规范](https://learn.microsoft.com/en-us/typography/opentype/spec/otff#font-collections)（偏移自文件起点计）。本机 `Apple Color Emoji.ttc` face 0 `head` 偏移 `0x348` 被错算为 `0x368`。 |
| **HarfBuzz `draw_glyph_or_fail` 不绘制 CFF** | `.mooncakes/wasmoffice/harfbuzz/src/font/draw_glyph.mbt:219-235` | 缺 `glyf`/`loca` 直接返回 `Ok(false)`；仅放开 `OTTO` 入口仍无法绘制 CFF/CFF2；[math-font-outline.mbt](../modules/layout/src/math-font-outline.mbt#L76-L82) 也直连该入口。 |
| **Skrifa `avar`/`CPAL v1`/`EBLC`/`sbix` 缺陷** | `.mooncakes/Milky2018/moon_skrifa/src/core/{variation.mbt:223-235, color.mbt:172-193, bitmap.mbt:478-642}` | `avar` 错读偏移 4（reserved）作 `axisCount`（规范为偏移 6，见 [avar 规范](https://learn.microsoft.com/en-us/typography/opentype/spec/avar)）；`CPAL v1` 索引偏移有误（HB `ot/color/cpal.mbt` 符合 [CPAL 规范](https://learn.microsoft.com/en-us/typography/opentype/spec/cpal)）；`EBLC` 子表偏移误作绝对偏移；`CBDT` 仅识格式 17；`sbix` 未处理 `dupe`。 |
| 数组下标充当持久引用 & 原始字节多处耦合 | [glyph.mbt](../modules/layout/src/glyph.mbt#L3-L16)、[screen-outline.mbt](../modules/layout/src/screen-outline.mbt#L26-L30)、[font.mbt](../modules/layout/src/font.mbt#L369-L383) | 淘汰复用下标会导致字形错指；`Face`/`FontRef`/`BytesView` 均持有源 `Bytes`；屏幕轮廓、PDF 编辑/外观/覆盖/脱敏/转换均读原始字节。 |
| 恢复日志锁死字体、字素路由未收口 | [recoverable-connection.ts](../packages/web-core/src/recoverable-connection.ts#L188-L327)、[line-measure.mbt](../modules/layout/src/line-measure.mbt#L342-L346)、[shape.mbt](../modules/layout/src/shape.mbt#L173-L215) | 建日志后拒绝 `"font"` 命令；塑形语言固定 `"und"`；虽计算字素簇但仍逐码点选字体并对 Emoji/ZWJ/VS 生成不支持诊断；`basic.docx` 含 `😀`。 |
| 双清单混放与构建覆盖风险 | [build-packages.mbtx](../tools/build-packages.mbtx#L409-L565)、[copy-assets.ts](../packages/wasm/src/copy-assets.ts#L579-L588)、[pack-sdk/main.mbt](../tools/pack-sdk/main.mbt#L200-L219) | `asset-manifest.json` 混放运行时产物与 6 字体及 `defaultProfile`；`src/assets.manifest.ts` 会被生成数据 `dist/assets.manifest.js` 覆盖。 |
| 跨语言 `profile` 渗透面大 | `modules/protocol/src`（120 行 `.mbt` 源声明 + 120 行 `.mbti` 生成接口）、[wasmoffice.h](../modules/ffi-native/include/wasmoffice.h#L128-L160) | 协议生成器、Wasm 导出、加载器、C ABI 与 6 门语言绑定均存在手写接线。 |

### 2.3 固定依赖真实能力矩阵

固定版本：`wasmoffice/harfbuzz@0.1.0`、`Milky2018/moon_skrifa@0.2.0`、`moon_zeno@0.1.6`（`modules/layout/moon.mod`）、`wasmoffice/pdflite@0.3.8`（`modules/formats/moon.mod`）。

| 能力 | 目录解析 | 塑形 | 轮廓提取 | 屏幕绘制 | 无 DOM 光栅 | PDF 输出 | 已验证样本 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| TTF (`glyf`/`loca`) | HB / Skrifa | HB `ot/shape` | HB / Skrifa | 已支持 | 已支持 | `pdflite` `CIDFontType2` | 现有 P1–P52 基线 |
| TTC / OTC (`ttcf`) | Skrifa 正确；HB 偏移待修 | 修 HB 后可用 | Skrifa 可用 | 待 F2 | 待 F2 | `pdflite` 支持集合索引，需扩 `font-policy` | 未验证 |
| OTF CFF / CFF2 (`OTTO`) | HB / Skrifa | HB `ot/shape` | 必须走 Skrifa `outline` | 待 F2 | 待 F2 | 需扩 `CIDFontType0`/`FontFile3` 或静态实例化 | 未验证 |
| Variable (`fvar`/`avar`/`gvar`/`HVAR`) | HB / Skrifa（`avar` 偏移待修） | HB `set_variations`（须隔离实例） | Skrifa | 待 F2（现固定 default） | 待 F2 | `pdflite` 内部 Skrifa 有 `subset_with_variations()`（收用户空间轴值） | 未验证 |
| `COLR v0/v1 + CPAL` | HB 符合规范（Skrifa `CPAL v1` 待修/不用） | HB `ot/shape` | HB 遍历（有限 paint 集合） | 需扩 `scene-opcodes.json` | 同步扩 Rust 光栅 | 矢量/Form XObject，待 F3 | 未验证 |
| `sbix`（如 `Apple Color Emoji.ttc` ~183.2 MiB） | 需区间读（含 `morx`） | 含 `morx` 的集合需路由 HB `aat/shape` | 位图不走轮廓；Skrifa 待修 `sbix dupe` | 需新位图指令 | 同步扩 Rust 光栅 | 解码 RGBA → `FlateDecode` + `SMask` + `ActualText` | 未验证 |
| `CBDT/CBLC` | 需区间读 | 独立 OT 路径（不强制 AAT） | Skrifa 待修 `EBLC` 与非 17 格式 | 需新位图指令 | 同步扩 Rust 光栅 | 解码 RGBA → `FlateDecode` + `SMask` + `ActualText` | 未验证 |

---

## 3. 五项冻结核心合同

在启动 F1 删除旧 `profile` 链路前，必须冻结以下五项合同。

```mermaid
flowchart TB
    subgraph Hosts["薄宿主 I/O 层（TS / Node / DSH / Native CLI / 多语言绑定）"]
        S["内嵌字体 / OS 系统目录 / 官方包 / 第三方包 / queryLocalFonts / 随包兜底"]
        IO["单飞去重 + 独立取消 + 缓存 + WOFF2 解压（队列外执行）"]
        S --> IO
    end

    subgraph ABI["统一传输信封（复用 *_call / wasmoffice_call + 独立控制回填）"]
        B["begin(op, inputs) -> complete | pending(opId, requests) | error"]
        Sup["supply(opId, reqId, result) -> acknowledged"]
        Res["resume(opId) -> complete | pending | error | cancel(opId) -> cancelled"]
    end

    subgraph Core["MoonBit 核心 (modules/fonts)"]
        Id["双表身份 (SourceFace vs ContentFace vs Instance)"]
        Reg["FontRegistry (共享 backing buffer + 分阶段 pin + LRU)"]
        Ver["独立版本令牌 (revision / catalogEpoch / fontEpoch / layoutId / fontSnapshotId)"]
        Out["输出合同 (同实例 + fsTypeRaw 有效交集 + 双层位图键)"]
        Id --> Reg --> Ver --> Out
    end

    IO <--> ABI <--> Core
```

### 3.1 合同 1：双表字体身份、授权隔离与不可冒充键

明确区分**来源侧授权记录**与**内容侧共享缓存**，同一 TTC/OTC 文件允许多个 face 引用同一 `FileRecord`：

```text
// manifest 与目录内结构
FileRecord   = { fileId, file, bytes, format, fileSha256, sfntSha256? }
FaceRecord   = { faceId, fileId, faceIndex, families, localizedFamilies, ... }

// 核心内部键（宿主提供的 fileId/faceId 仅作来源内标识）
sourceKey    = trustedConfigId + packId + manifestDigest
SourceFace   = (sourceKey, faceId)                        // 授权、信任等级、来源失败状态隔离
ContentFace  = (sfntKey, faceIndex)                       // sfntKey = decodedSfntSha256；共享解析缓存
Instance     = (ContentFace, canonicalDesignCoords, normalizedCoords)
Outline      = (Instance, glyphId, outlineMode)
```

- **内容共享与授权隔离**：解析缓存按 `ContentFace`/`Instance` 共享，但**授权判定、嵌入许可、信任等级与来源级失败状态严格按 `SourceFace` 隔离**。同一字节若同时出现在受限来源和已授权来源，两者互不越权、互不连带熔断。
- **传输与内容哈希分离**：`fileSha256`（传输字节，如 WOFF2）与 `sfntSha256`（解压后 SFNT/TTC）分字段存储。
- **稳定句柄与来源授权绑定**：活跃文档使用单调递增、永不复用的 `FaceHandle` 与 `InstanceHandle`，禁止以数组下标作为 `Glyph.font` 引用。遵循不变量：
  ```text
  InstanceHandle -> (SourceFace, Instance)   // 每个字形保留实际命中的授权来源
  Instance       -> shared immutable ContentFace + coords
  ```
  派生 `TextProbe`、格式转换、恢复、PDF 子集与脱敏合并均保留该来源绑定，合并导出前逐个校验授权；`os2Version` 与 `fsTypeRaw` 以实际字体字节解析结果为准，manifest 与宿主策略只能收紧。
- **跨包去重与冲突**：同一来源内禁止重复 `fileId`、重复规范化 `file`、重复 `faceId` 或重复 `(fileId, faceIndex)`；不同来源间允许同 `sfntKey` 并按授权记录共存。

### 3.2 合同 2：内存所有权、pin 生命周期与弹性预算

在当前依赖下，`HB Face`、`HB Blob`、`Skrifa FontRef` 与 `BytesView` 均直接引用源 `Bytes`，因此采用可验证的共享所有权模型：

- **不可变共享 backing buffer**：按 `sfntKey`（或 `fileSha256`）引用计数共享；同一 TTC 的多个活跃 face 共享同一份 buffer。最后一个引用释放时整组回收。
- **四类明确 pin 作用域**（覆盖主会话与 `fork_render_resources()` 派生的所有 `TextProbe`）：
  1. `layout` pin：单次分页/布局计算期间固定本轮命中的实例；结束后释放至会话热缓存。
  2. `draw` pin：单页/视口绘制帧生成期间固定该帧实例；绘制完成或取消后立即释放。
  3. `export` pin：PDF 导出按实例**分批子集化并立即释放原字节引用**，消除 [write.mbt](../modules/formats/src/pdf/write.mbt#L89-L93) 全量同时持有全部源字节的峰值。
  4. `pending` / 终态分离：`pending` 挂起期间**保留**恢复所需的不可变输入、游标与必要 pin，仅释放可重建的临时资源；进入终态（`complete` / `error` / `cancel` / `close`）后统一释放全部挂起输入与操作级 pin，并作废未完成请求。
- **LRU 与工作集超限**：稳定句柄长期保留；LRU **只淘汰未固定资源**（卸载解析对象与 buffer 后可按内容身份重建）。若单次不可拆分工作集仍超过 `maxActiveFacesPerDoc` 或 `maxResidentBytes`：
  - `interactive`：按使用频次固定高频 face，超出部分确定性降级至已固定兜底并上报 `font-budget-exceeded`；
  - `strict`：确定性返回 `font-budget-exceeded`，不静默替代。
- **逻辑常驻预算 vs 传输峰值**：单独记账 C ABI 连续复制缓冲区（`wasmoffice_capi.c:379-404`、`native-bridge.mbt:83-85`）、WOFF2 并发解压峰值与位图解码峰值（见 §6.1）。

### 3.3 合同 3：Pull 事务信封、双 queue 解耦、版本令牌与恢复

#### 3.3.1 显式传输信封

不把 `pending` 塞进现有同步 `call<T>()` 的业务返回值里；统一为四段式信封（挂起期间**不发布输出槽、不发场景增量、不改业务返回**）：

```text
begin(operation, inputs)
  -> complete(value)
   | pending(operationId, commitPhase, requests[])
   | error(failure)

supply(operationId, requestId, status: "supplied" | "unavailable" | "cancelled", attachmentSlot?, reason?)
  -> acknowledged                                    // 仅更新该 requestId，不清空其他挂起输出槽

resume(operationId)
  -> complete(value) | pending(operationId, commitPhase, requests[]) | error(failure)

cancel(operationId)
  -> cancelled                                       // 释放核心内保留的不可变输入与 pin
```

- **请求字段与世代隔离**：每条 `FontResourceRequest` 携带 `sourceKey`、`fileId` 与全局唯一不复用的 `requestId`（`operationId` 内嵌 `sessionGeneration`），宿主无需重新解释字体匹配逻辑。`supply` 必须校验当前会话世代、`operationId`、`requestId` 与 `catalogEpoch`，只消费一次；重复、过期与已取消回填不得修改注册表。
- **两层挂起与恢复重放语义**（对齐现有编辑先于绘制与恢复日志语义，见 `packages/{docx,xlsx}/src/worker/index.ts`、`packages/web-core/src/frame.ts`、`packages/web-core/src/recoverable-connection.ts:614-643` 与 [sdk.md](references/sdk.md#首要平台wasm--web-浏览器)）：
  - `commitPhase = "pre-commit"`：模型未变更；取消或 Worker 丢失后可安全重发。
  - `commitPhase = "post-commit-view"`：**同一活动会话内**禁止重复执行已提交事务，视图挂起、取消和失败均保留提交结果并仅恢复视图。**Worker 丢失后**，新 Worker 从原件打开并按**已确认日志**及对应字体快照重放每条已确认事务（仅应用一次）；提交后、回执确认前丢失的事务沿用既有 `unconfirmedEdit` 语义，不自动假定成功或失败。
- **绕过占用队列防死锁**：`supply`、`cancel` 与 `resume`（或由挂起任务内部直接继续执行）必须绕过被挂起请求占用的 `worker-queue`、`recoverable-connection` 串行队列及 Node 会话锁（类似 Node [worker-thread.ts](../packages/node/src/worker-thread.ts#L895-L931) 的 `rangeReply` 控制通道）；进入 MoonBit 核心的每次调用仍保持串行且自包含。
- **首屏兜底与后台重排**：首屏兜底布局作为一次**完整独立完成的布局结果**发布（不破坏 `pending` 不发布半成品场景的约束）；后台字体拉取完成后递增 `fontEpoch` 并触发增量重排。
- **`gen-sdk` 协议归属**：业务操作进入 `tools/gen-sdk` 生成 TS/Rust/Python 类型；`begin`/`supply`/`resume`/`cancel` 作为内部传输控制信封在 `ffi-wasm`、`ffi-native/capi` 与宿主 runtime 中统一实现。低层同步 SDK（如 `exportPdf()`）显式区分纯同步无挂起入口与异步驱动 Pull 入口。

#### 3.3.2 进展判据（取代“集合严格缩小”）

每条资源请求按 `unrequested -> requested -> supplied | unavailable | cancelled` 流转。每轮满足以下任一条件即视为**取得有效进展**：
- 一个新资源校验通过并安装；
- 一个候选被确定排除；
- 分页/绘制游标推进（对齐 DOCX 分页+可见页与 Node `renderPages()` 逐页拉取）；
- 一个资源依赖阶段完成（如 `face -> glyph-bitmap` 或 `face -> sfnt-range`）。

仅当**重复请求同一未变化资源**时判定循环死锁；总请求数、总字节与 `maxFetchRounds`（单依赖阶段保护上限）作为兜底。`unavailable` 细分为 `source-failed`（仅隔离该 `SourceFace`）、`invalid-content`（隔离该 `ContentFace`）、`transient-network`（可重试）与 `budget-exceeded`。

#### 3.3.3 五个独立版本与恢复一致性

| 令牌 | 变化条件 | 用途 |
| --- | --- | --- |
| `revision` | 文档模型变更 | 编辑确认、撤销/重做 |
| `catalogEpoch` | 来源、目录或策略变更 | 目录刷新与旧请求淘汰 |
| `fontEpoch` | 实际字体选择或度量变更 | 缓存与布局失效（纯字节重载不递增） |
| `layoutId` | 布局结果重新发布 | 拒绝跨字体世代的旧选区几何/命中测试 |
| `fontSnapshotId` | 已固定的选择、实例与内容映射 | 绑定恢复日志与流式导出（如 `renderPages()`） |

- 影响排版的恢复事务必须记录其 `fontSnapshotId`（升级 [recoverable-connection.ts](../packages/web-core/src/recoverable-connection.ts#L188-L645)），且 `fontSnapshotId` **必须指向可持久化、可跨 Worker 重新解析的内容映射**（禁止使用会话内递增句柄作为跨 Worker 恢复身份）；重开时若资源缺失或摘要漂移，进入既有 `recoveryBlocked`。
- **与 `inputLimits()` 同步**：预算在会话初始化时冻结并写入 `inputLimits()`；若调用方更新目录并改变预算，必须触发显式限额刷新协议后再允许向 Worker 克隆字节。

### 3.4 合同 4：格式边界与 OOXML 语义

- 格式层（DOCX / PPTX / XLSX / PDF）继续拥有继承、主题展开（`majorFont`/`minorFont`）与选槽逻辑；不在 `modules/fonts` 中重写 OOXML 解释器。
- 共享字体层接收解析后的规范化请求（槽位、语言、方向、字体名、字号、字重/斜体/字宽），并修复 [line-measure.mbt](../modules/layout/src/line-measure.mbt#L342-L346) 固定传 `"und"` 给塑形器的问题；补齐 DOCX `w:lang` 三语言字段、`w:sym`、PPTX `a:sym` 与 XLSX `scheme/charset`。
- **内部读取与 PDF 嵌入授权彻底解耦**：逐一显式区分所有原始字节消费者——[screen-outline.mbt](../modules/layout/src/screen-outline.mbt#L28-L124)、[input-resources.mbt](../modules/formats/src/pdf/input-resources.mbt#L340-L349)、[input-field-appearance.mbt](../modules/formats/src/pdf/input-field-appearance.mbt#L242-L284)、[input-source-edit.mbt](../modules/formats/src/pdf/input-source-edit.mbt#L358-L370)、[input-overlay.mbt](../modules/formats/src/pdf/input-overlay.mbt#L235)、[convert.mbt](../modules/formats/src/pdf-convert/convert.mbt#L63-L106)、[input-redaction.mbt](../modules/formats/src/pdf/input-redaction.mbt#L164-L573) 与 [write.mbt](../modules/formats/src/pdf/write.mbt#L89-L93)。PDF 源字体保留原作用域，不污染会话通用回退池；脱敏重建保持原程序与身份隔离。
- **PUA 与 Apple SF Symbols**：禁止以 `PUA` 范围判定受限 Apple 符号（避免误伤 [paragraph-marker.mbt](../modules/layout/src/paragraph-marker.mbt#L78-L81)、[glyph-outline.mbt](../modules/layout/src/glyph-outline.mbt#L21-L30) 与 DOCX `0xF000` 符号映射及合法企业图标）。仅依据可验证字体身份、`fsTypeRaw` 与宿主授权策略判定。

### 3.5 合同 5：输出合同（同实例、权限交集与位图双键）

- **统一轮廓层**：HB 负责塑形与定位；统一轮廓抽取层覆盖 `glyf`（HB/Skrifa）与 `CFF`/`CFF2`（Skrifa），同步迁移 [math-font-outline.mbt](../modules/layout/src/math-font-outline.mbt#L76-L82)。F2 若开放某种格式预览但 PDF 子集输出尚未支持，必须明确返回 `unsupported-font-export` 而非误入 TTF writer。
- **Variable Font 双坐标实例**：`Instance` **同时保存**规范化设计坐标（供 `pdflite` 内部 Skrifa `subset_with_variations()` 使用，接收用户空间值如 `wght=700`）与标准化坐标（供 HB/外部 Skrifa 使用）；禁止原地修改共享 `HB Font` 的 `set_variations`。固定轴顺序、缺省值、裁剪、精度、`opsz` 自动取值与 `avar` 处理。
- **位图字形逻辑归 MoonBit + 双层缓存键**：
  - 通用 `FontSource` 只提供文件与区间读取；MoonBit 解析 strike、`ppemX`/`ppemY`、`originX`/`originY`、尺寸与偏移（可选远程位图服务仅返回经校验的结构化结果）。
  - 源位图键：`(sfntKey, faceIndex, glyphId, strikePpemX, strikePpemY)`；目标栅格键另含目标字号、缩放、DPR、滤波与颜色策略。
- **PDF 分格式输出映射**：
  - TrueType：维持 `(glyphId, text)` 多 CID + `CIDToGIDMap`（`FontFile2` / `CIDFontType2`）。
  - CFF1：`pdflite/subsetter/cff.mbt:439-454` 重写 charset 使新 GID 等于 CID，必须独立定义 CID、宽度与 `ToUnicode`（对同 GID 多文本单独验证提取）。
  - CFF2 静态实例：验证 `subset_with_variations()` 输出及三次→二次细分误差（`to_quads(0.025)`）。
  - 位图 Emoji：经有界解码为 RGBA 后复用 [write-images.mbt](../modules/formats/src/pdf/write-images.mbt#L35-L78)（`FlateDecode` + `SMask`）并保留 `ActualText`（[write.mbt](../modules/formats/src/pdf/write.mbt#L42-L63)）。
  - 脱敏重建（[font-clean.mbt](../modules/formats/src/pdf/font-clean.mbt)）：明确允许的转换误差与不可重建时的拒绝结果。
- **大字体区间读取一致性**：本地文件绑定已验证句柄与内容快照；远程区间依赖固定版本与强 ETag 或分块摘要（对齐 [sdk.md](references/sdk.md) 区间合同）；HB 侧复用 `Face::set_table()`（`HB/face/face.mbt:118-124`）按需组装表。
- **有效权限交集**：

```text
effectivePermissions =
    fontPermissions(os2Version, fsTypeRaw)
  ∩ sourceLicense
  ∩ hostPolicy
  ∩ outputCapabilities
```

---

## 4. 双清单拆分与开放协议

统一采用**点分角色命名（`*.manifest.json`）**。

### 4.1 `assets.manifest.json`（构建产物与解析器分名）

```text
packages/wasm/src/parse-assets-manifest.ts   -> dist/parse-assets-manifest.js
(build-packages.mbtx 生成)                    -> dist/assets.manifest.json
(build-packages.mbtx 生成)                    -> dist/assets.manifest.js
(build-packages.mbtx 生成)                    -> dist/assets.manifest.d.ts
(构建元数据，仅供 copy-assets/本地解析)          -> dist/worker-packages.generated.json
(随包兜底字体包)                               -> dist/fonts/fonts.manifest.json
```

- `assets.manifest.json` 仅保留运行时验证字段：`version`、`abi`、`engines`、`inspect`、`collaboration`、`importers`、`workers`（`{ file, sha256, size }`）。
- `worker.package` 与 `worker.exportPath` 保留在 `worker-packages.generated.json` 等可信构建元数据中，继续支撑 [copy-assets.ts](../packages/wasm/src/copy-assets.ts#L579-L588) 与 [web-routes.ts](../packages/dsh-wasmoffice/src/host/web-routes.ts#L128-L149) 的独立安装包定位。
- 彻底删除 `fonts`、`defaultProfile`、`profile` 字段；原 `Cambria Math` 与粗斜体回退语义迁入新的默认 `FontPolicy`。
- **保留随包字体独立信任锚点**：构建时将随包兜底 `fonts/fonts.manifest.json` 的 SHA-256 摘要写入 SDK 可信构建元数据（或编译为常量），避免仅依赖部署目录内同源清单自校验。

### 4.2 `fonts.manifest.json`（v1 开放协议）

清单拆分 `files[]` 与 `faces[]`，允许 TTC/OTC 多 face 共享同一文件，同时支持文件级许可证（覆盖 OFL + DejaVu Math 等混合包，参考 `examples/web-sdk/fonts/NOTICE`）。示例假设清单位于 `fonts/fonts.manifest.json`，`file` 相对清单自身目录解析：

```json
{
  "schemaVersion": 1,
  "packId": "wasmoffice-core",
  "version": "1.0.0",
  "unicodeVersion": "16.0.0",
  "noticeFile": "NOTICE",
  "files": [
    {
      "fileId": "noto-sans-sc-vf",
      "file": "NotoSansSC-VF.woff2",
      "bytes": 6291456,
      "format": "woff2",
      "fileSha256": "<64-hex-transport-sha256>",
      "sfntSha256": "<64-hex-decoded-sfnt-sha256>",
      "woff2Decoder": "wasmoffice-woff2-v1",
      "license": "OFL-1.1",
      "attributionUrl": "https://fonts.google.com/noto/specimen/Noto+Sans+SC"
    }
  ],
  "faces": [
    {
      "faceId": "noto-sans-sc-vf",
      "fileId": "noto-sans-sc-vf",
      "faceIndex": 0,
      "families": ["Noto Sans SC", "思源黑体"],
      "localizedFamilies": { "zh-CN": "思源黑体", "en-US": "Noto Sans SC" },
      "metricEquivalents": [],
      "weight": 400,
      "stretch": 100,
      "italic": false,
      "obliqueAngle": 0,
      "axes": { "wght": [100, 400, 900] },
      "generic": "sans-serif",
      "colorKind": "none",
      "scripts": ["Hans", "Latn"],
      "coverageBlocks": {
        "encoding": "unicode-blocks-bitset-v1",
        "bytes": 43,
        "data": "<base64-43-bytes>"
      },
      "os2Version": 4,
      "fsTypeRaw": 0
    }
  ]
}
```

#### 关键约束

- **WOFF2 摘要可复现性**：依据 [WOFF2 规范第 5 节](https://www.w3.org/TR/WOFF2/#table_format)，不同解码器可能产出字节略有差异的合法 SFNT。官方包必须锁定 `woff2Decoder` 版本与重建规则（并纳入恢复身份）；第三方包若未声明固定解码器，`sfntSha256` 仅作可选提示，强制校验 `fileSha256` 并由 MoonBit 重解析验证内容。
- **`coverageBlocks` 规范化**：`unicodeVersion` 为清单级继承字段（单 face 可覆写）；`unicode-blocks-bitset-v1` 固定按 Unicode 官方 `Blocks.txt` 区块升序排列（LSB-first，Unicode 16.0 共 338 块，占 43 字节）。**未验证的第三方覆盖声明只能参与排序，不得硬排除候选**；最终覆盖以真实 `cmap`（含 format 14）与塑形结果为准。
- **整 face 优先**：F1/F2 默认整 face 加载；禁止按字频任意切分 `cmap`。后续若引入分片包，必须提供同源完整字体身份、特性闭包与字素/IVS 安全边界。
- **Schema 边界校验**：拒绝编码后路径穿越、`..`、绝对路径、反斜杠、协议头、查询串；拒绝来源内重复 `fileId`/规范化 `file`/`faceId`/`(fileId, faceIndex)`；校验轴范围、数组与字符串长度、总目录字节数。
- **度量等价**：`metricEquivalents` 仅填写有实测度量证据的映射，不凭主观相似度声明等价。

---

## 5. 匹配算法、跨语言 ABI 与薄宿主层

### 5.1 字体匹配优先级与字素回退

1. **质量分级优先，来源顺序只打破同级平局**：
   - `level 0`：文档内嵌字体或宿主显式强制覆盖（按策略）
   - `level 1`：精确家族名（规范化大小写、空白、全角）与 `localizedFamilies`
   - `level 2`：可信别名与已证实 `metricEquivalents`
   - `level 3`：同 `generic` + 匹配 `lang`/脚本的回退候选
   - 同级先按来源优先级，最终按 `ContentFace` 内容身份稳定排序，保证兜底来源的 `generic` 绝不压过后续来源的精确家族。
2. **CSS Fonts 4 样式匹配**：按 `stretch -> style (italic/oblique/normal) -> weight`（含 400–500 规则）选择最佳 face（见 [CSS Fonts 4](https://www.w3.org/TR/css-fonts-4/#font-matching-algorithm)）。
3. **字素簇回退与旧诊断清理**：以 [UAX #29](https://www.unicode.org/reports/tr29/#Grapheme_Cluster_Boundaries) 字素簇为单位路由（Emoji ZWJ、肤色、Regional Indicator、汉字 IVS 不拆散）；移除 [shape.mbt](../modules/layout/src/shape.mbt#L207-L215) 中在塑形成功后仍无条件发射的旧不支持诊断，明确 ZWJ 未合成、IVS 未命中与组合附标缺失各自的降级行为。
4. **`strict` 允许项**：显式声明允许的别名、度量等价替代与合成粗体集合，未命中即确定性失败。

### 5.2 跨语言 Pull ABI（最小新增导出，复用 `*_call` / `wasmoffice_call`）

- 递增 `sdk-release.json` 与 `modules/protocol/src/common/scalars.mbt` ABI 版本（当前为 `19`），优先通过现有 `*_call` 与 `wasmoffice_call` 传递 `begin`/`supply`/`resume`/`cancel`。
- C ABI（[capi.mbt](../modules/ffi-native/src/capi/capi.mbt#L17-L173)、`wasmoffice_capi.c:378-410`）：禁止跨异步 I/O 持锁或保留全局 `staged_attachments`；`supply` 为自包含调用且不清空挂起输出槽；明确区分传输层 `TagOk` 与 JSON 业务错误；规定同句柄串行、独立句柄并发、UTF-8、空附件、关闭后回填与销毁顺序。

### 5.3 TypeScript 薄包 `@wasmoffice/fonts`

加入 `tools/build-packages.mbtx` 构建包列表与 `tools/pack-sdk/main.mbt` 白名单。`FontSource` **不接受自声明 `trust`**——外部来源仅声明 `kind`，由核心依据可信配置和摘要判定信任等级：

```ts
export interface FontSource {
  readonly id: string;
  readonly kind: "embedded" | "system" | "official-pack" | "http-pack" | "local-pack" | "dsh-host" | "browser-local";
  loadManifest(signal?: AbortSignal): Promise<string>;
  fetchFile(fileId: string, signal?: AbortSignal): Promise<Uint8Array>;
  fetchRange?(
    fileId: string,
    offset: number,
    length: number,
    etagOrVersion: string,
    signal?: AbortSignal,
  ): Promise<Uint8Array>;
}
```

内置适配器：
- `bundledCoreFonts({ manifestUrl? })`：随静态资源部署的离线兜底包（F1 即交付最小可用版本）。
- `officialFontPacks({ packs, origin?, version?, cache? })`：默认**不静默联网**，SDK 内置可信 manifest 摘要与版本锚点；Node 缓存通过 `createNodeFontCache({ dir })` 传入。
- `httpFontPack({ manifestUrl, headers?, allowOrigins?, cache? })`：任意第三方 CDN、S3/R2 或企业内网。
- `localFontPack({ dir })`（`@wasmoffice/fonts/node`）：离线本地目录字体包（服务端确定性导出）。
- `systemFonts({ dirs?, cacheDir?, limits? })`（`@wasmoffice/fonts/node`）：白名单目录、最大深度/文件数/扫描总量上限；fd 句柄打开后核对真实文件身份防符号链接逃逸与 TOCTOU；`mtime + size` 仅作增量提示，供给前核验摘要。
- `dshHostFonts({ apiBase })`：消费专用 **owner-only** 端点（不回退到宽松 loopback）；`file` 与 `range` 共享**同一个文件级授权检查**（验证 owner、活动会话、文件来源、内容版本与再分发许可），仅预览且禁止远程传输的字体**不得**通过 `range` 交付原始字节：
  - `GET /wasmoffice-api/fonts/catalog`
  - `GET /wasmoffice-api/fonts/file/:fileKey`
  - `GET /wasmoffice-api/fonts/range?fileKey=...&offset=...&length=...&ver=...`
- `browserLocalFonts()`：Chromium 可选，仅在用户手势下触发 `window.queryLocalFonts()`。

共享缓存与取消：
- 单飞去重使用独立订阅者取消（全部订阅者取消才中止底层请求）；不将 `BroadcastChannel` 当作互斥锁。
- 浏览器 `Cache API` 仅缓存公开/已验证远程字体包（系统字体与文档内嵌字体默认不进公共持久缓存）；配额耗尽/隐私模式/淘汰时自动退回内存运行。

---

## 6. 弹性预算、安全边界与 `OS/2.fsType` 权限矩阵

### 6.1 弹性 `FontBudget`（设计预算，待实测校准）

统一写入会话初始化预算与 `inputLimits()`（保留向 Worker 克隆前的预检查）：

| 参数 | `browser` 设计默认值 | `node / dsh-host / native` 设计默认值 | 保护目标 |
| --- | --- | --- | --- |
| `maxActiveFacesPerDoc` | `48` | `96` | 单文档可固定活跃 face 数；未固定资源按 LRU 淘汰。 |
| `maxResidentBytes` | `96 MiB` | `256 MiB` | backing buffer + 解析/实例/轮廓缓存可达总量。 |
| `maxSingleFileBytes` | `48 MiB` | `64 MiB` | 整包加载文件上限（更大集合走区间读）。 |
| `maxDecompressedWoff2Bytes` | `48 MiB` | `64 MiB` | 单个 WOFF2 实际流式解压上限（不轻信头 `totalSfntSize`）。 |
| `maxInFlightDecodeBytes` | `64 MiB` | `192 MiB` | 并发解码/传输总在途字节预留（防 4×48=192 MiB 尖峰 OOM）。 |
| `maxCatalogFaces` | `4096` | `8192` | 单会话轻量目录 face 上限。 |
| `maxBitmapPixels` / `maxBitmapBatchBytes` | `512×512` / `8 MiB` | `1024×1024` / `16 MiB` | 防 `sbix`/`CBDT` PNG 炸弹（另限单边长度与压缩字节）。 |
| `maxConcurrentFetches` | `4` | `8` | 宿主并发 I/O 上限。 |
| `maxFetchRoundsPerStage` | `4` | `4` | 单依赖阶段最终保护上限（主判据见 §3.3.2）。 |

### 6.2 安全与 DSH 隔离

- **默认离线**：未显式配置远程 `FontSource` 时零外部请求；远程包默认要求 `https:`（仅显式允许本机 loopback `http:`）、`redirect: "error"` 与流式字节上限 + 摘要校验。
- **DSH 专用鉴权与 `dsh-app:` 策略**：`/wasmoffice-api/fonts/*` 强制验证 owner 身份与会话撤销，施加并发、速率与累计字节限制；明确 Electron `dsh-app:` 可信 origin、`connect-src`、`worker-src` 与本地资源读取策略。
- **畸形输入隔离**：畸形 SFNT/TTC/CFF/Variable/COLR/WOFF2/PNG 有界拒绝并隔离对应 `SourceFace`/`ContentFace`，不得崩溃会话或污染跨会话缓存。

### 6.3 `OS/2.fsType` 权限组合规则

依据 [OpenType OS/2.fsType 规范](https://learn.microsoft.com/en-us/typography/opentype/spec/os2#fstype)，先按 `os2Version` 处理历史位（v0–v1 忽略第 4–15 位；v0–v2 若低四位出现多个许可位，按最严格位保守裁决并记录诊断），再计算操作权限（最终仍需与 `sourceLicense ∩ hostPolicy ∩ outputCapabilities` 取交集）：

| 条件（`fsTypeRaw` / 表缺失） | 源文档显示 | 新增文本编辑 | 普通子集嵌入 | 完整单 face 嵌入 | 原生位图嵌入 | 脱敏重建 |
| --- | --- | --- | --- | --- | --- | --- |
| 缺少 `OS/2` 表 | 允许（仅源字形） | 默认拒绝 | **拒绝** | **拒绝** | 拒绝 | 拒绝 |
| `fsTypeRaw == 0` | 允许 | 允许 | 允许 | 允许 | 允许（若有） | 允许（按重建规则） |
| `0x0100`（低四位为 0 + 禁子集） | 允许 | 允许 | **拒绝** | 允许（仅单 face，禁 TTC 整包） | 允许（若有） | **拒绝** |
| `0x0008`（可编辑，无 `0x0100`/`0x0200`） | 允许 | 允许 | 允许 | 允许 | 允许（若有） | 允许 |
| `0x0004`（只读预览/打印，无 `0x0100`/`0x0200`） | 允许 | **拒绝**（真正只读） | 仅只读嵌入并标注 | 仅只读嵌入并标注 | 仅只读 | **拒绝**（防解除只读语义） |
| `0x0104`（`0x0004 \| 0x0100`） | 允许 | **拒绝** | **拒绝** | 仅只读单 face 嵌入 | 仅只读 | **拒绝** |
| `0x0208`（`0x0008 \| 0x0200`） | 允许 | 允许 | **拒绝**（禁矢量轮廓） | **拒绝**（禁矢量轮廓） | 仅字体原生位图（禁临时转位图） | **拒绝** |
| `0x0300`（`0x0100 \| 0x0200`） | 允许 | 按低四位 | **拒绝** | **拒绝** | 仅完整原生位图（否则拒绝） | **拒绝** |
| `0x0002`（Restricted） | 仅本机已有且授权 | **拒绝** | **拒绝** | **拒绝** | **拒绝** | **拒绝** |

TTC 整包可能含未获授权的其他 face，禁止对 `no-subsetting` TTC 直接整包嵌入。

---

## 7. Day-One 完整清理与迁移清单

完成迁移后通过符号检索、包导出检查与构建产物检查确认无旧路径残留。

- **工作区与构建**：`moon.work`（注册 `modules/fonts`）、`tools/build-packages.mbtx`（加入 `@wasmoffice/fonts` 并分离解析器与生成清单）、`tools/build-example.mbtx`、`tools/pack-sdk/main.mbt`（新包白名单 + 双清单校验，移除硬编码 6 字体检查）、`tools/prepare-dependencies.mbtx`（记录并重放 HB TTC 补丁或固定升级版本）。
- **MoonBit 与协议**：删除 `modules/layout/src/font-profile.mbt`；新建 `modules/fonts`；更新 `modules/protocol/src`（120 行 `.mbt` `RequestProfile` 源声明及再生 `.mbti`）、`sdk-release.json`、`modules/bridge/src/{docx,xlsx,pptx,pdf}`、`modules/ffi-wasm`、`modules/sdk`、`modules/ffi-native/include/wasmoffice.h`、`modules/ffi-native/src/native-bridge.mbt` 与 `src/capi/`。
- **TS SDK**：`packages/wasm`（`parse-assets-manifest.ts`、`assets.manifest.*`、`worker-packages.generated.json`、`package.json`、`copy-assets.ts`、`assets.ts`、`assets-config.ts`、`loader.ts`、`abi/session.ts`）、`packages/web-core`（`connection.ts`、`worker-queue.ts`、`worker.ts`、`recoverable-connection.ts`、`frame.ts`）、`packages/node`（`assets.ts`、`pool.ts`、`render.ts`、`worker-thread.ts`、`importers.ts`、`collaboration-runtime.ts`）、`packages/{docx,xlsx,pptx,pdf}/src/headless.ts`、`packages/react/src/docx/{file.ts,docx-format.tsx}`、`packages/agent-mcp/src/{deck-pptx.ts,deck-pptx-table.ts}`、`packages/dsh-wasmoffice`。
- **示例、官网、Native 与绑定**：`examples/web-sdk/fonts.ts`、`examples/dev/vite.config.ts`、`apps/website/src/pages/[locale]/index.astro`、`apps/website/src/worker.ts`、`apps/website/public/_headers`、`native/crates/wasmoffice-sys/src/lib.rs`、`native/crates/wasmoffice-host/src/{fonts.rs,session.rs}`、`native/crates/wasmoffice-cli/`，以及全部 6 个绑定：Python `_native.py`、Go `wasmoffice.go`、Java `WasmOfficeSession.java` & `WasmOfficeEngine.java`、.NET `WasmOfficeNative.cs`、Dart `engine.dart` & `native_abi.dart`、Swift `WasmOffice.swift`。
- **测试**：迁移 `test-lab/tests/browser/p23-regressions.spec.ts`、`test-lab/tests/integration/node-sdk-regressions.test.ts` 等旧清单/profile 断言。

---

## 8. 分阶段实施计划与验收标准

| 阶段 | 交付范围 | 必须通过的验收 |
| --- | --- | --- |
| **冻结前** | 评审并冻结 §3 五项核心合同 | 身份/授权、Pull 信封、pin、五令牌版本、权限组合均可独立描述成功/失败/取消/关闭。 |
| **F1** | 双清单拆分 + `worker-packages.generated.json` + 随包清单信任锚；`modules/fonts` 与 Pull 信封 + 恢复日志改造；最小 `@wasmoffice/fonts`（`bundledCoreFonts` + 默认 `FontPolicy`）；全端 TTF 闭环及全部绑定迁移（**推荐首个垂直切片：DOCX + 随包 TTF + Pull + 编辑恢复 + PDF 导出**，跑通后再同步迁完其余三格式与全部绑定） | 四格式打开/编辑/保存重开；**4 个 Worker 终止恢复测试**：(1) 提交前终止模型未变；(2) 提交后确认前终止保留 `unconfirmedEdit`；(3) 确认后终止恢复已确认编辑且仅出现一次；(4) 视图恢复期间终止不产生额外编辑或撤销记录；迟到/重复/跨世代回填拒收；**同字节不同来源授权 TTF 用例**；跨句柄 C ABI 并发与关闭销毁；**小体积 47/48/49 face 测试**（避免先撞字节上限）；字节预算先耗尽；`basic.docx`（含 `😀`）无彩色字体时 `.notdef` 可见占位不崩页；现有 TTF `fsTypeRaw` 与脱敏保护；`bun run check:sdk` 通过；双清单独立安装验证。 |
| **F2** | 可复现 HB TTC 补丁 + Skrifa `avar` 修复；TTC/OTC、CFF/CFF2（Skrifa 轮廓）、Variable 双坐标实例隔离；OOXML 完整槽位与语言（修 `"und"`）；`systemFonts`/`httpFontPack`/`localFontPack`/`dshHostFonts`/`browserLocalFonts` 与 WOFF2 限流解压；未支持 PDF 输出明确拒绝 | 真实含共享表与独立表的 `.ttc`/`.otc` 对照校验 `head`/`name`/`cmap`/GID/advance；多轴 Variable 跨实例隔离；CJK/RTL/IVS/ZWJ 字素回退；取消/迟到响应/多 Tab 去重/WOFF2 炸弹与并发峰值；**零外部请求**与**完全离线可用**分别验收；DSH owner-only、TOCTOU 与 `dsh-app:` 策略验证。 |
| **F3** | `COLR v0` 与明确列举的 `v1` 子集（以 HB `CPAL` 为准，限制渐变/变换/合成/前景色/调色板与节点/深度/像素预算；同步 `bun run check:scene-opcodes`）；`sbix`/`CBDT` 有界区间读取（`Face::set_table()`）、`EBLC`/`sbix dupe` 修复、AAT `morx` 路由；PDF `CIDFontType0`/`FontFile3`、`subset_with_variations()`、RGBA `FlateDecode`+`SMask`+`ActualText` 与脱敏隔离 | `basic.docx`（配置彩色字体后）正确显示 `😀`；Chromium/Node/Native 同输入与多 DPR 对照；CFF 同 GID 多文本 `ToUnicode` 提取验证；PDF 字体嵌入、透明度、脱敏隔离与组合 `fsTypeRaw`（`0x0100`/`0x0104`/`0x0208`/`0x0300`）拒绝验证。 |
| **F4** | 官方字体包构建流水线（输出 `fonts.manifest.json`、WOFF2、文件级许可/NOTICE 与 SDK 摘要锚点，仅在用户授权后发布）；跨语言便捷适配器 | 锁定字体字节、解码器、实例、引擎、渲染器、DPI 后完成跨平台布局与输出对照；全部语言绑定并发往返；官方包离线安装复现。 |

### 可接受取舍与延后项（不阻塞 F1 冻结）

以下边界按工程 ROI 显式收窄或延后到对应阶段，不在 F1 过度设计：

| 项目 | 归属阶段 | 取舍与安全边界 |
| --- | --- | --- |
| 古老 OS/2 表、保留位及极罕见位组合 | F2–F3 | 未明确支持的组合保守拒绝，不破坏常用字体 |
| `avar` v2、`MVAR` 及冷门可变轴组合 | F2 | 明确声明支持范围，未支持时诊断或拒绝 |
| WOFF2 不同解码器的逐字节一致输出 | F2–F4 | 官方包锁定解码器版本即可 |
| `COLR v1` 全量 paint 图元 | F3 | 先实现有限子集，其余安全降级 |
| `CBDT` 非 17 格式及特殊 `sbix` 数据 | F3 | 不影响 TTF/TTC/CFF 主架构 |
| 大字体 HB 按表装配与 CFF 曲线误差阈值 | F3 | 复用 `set_table()`，未支持输出走 `unsupported-font-export` |
| Unicode 新版本位图差异与跨 Tab 完全互斥下载 | F2 | 未验证声明不硬排除候选；允许偶发重复下载，保证取消隔离 |
| 48/96 face 及各 MiB 设计默认值 | F1 实测 | 上表为待校准默认值，实施时按真实样本调优 |
| 官方字体包生产发布流水线 | F4 | 暂不提前建设发布基础设施 |

### 上游参考依据

- [OpenType Font Collections (`ttcf`)](https://learn.microsoft.com/en-us/typography/opentype/spec/otff#font-collections)
- [OpenType `OS/2.fsType`](https://learn.microsoft.com/en-us/typography/opentype/spec/os2#fstype)
- [OpenType `avar`](https://learn.microsoft.com/en-us/typography/opentype/spec/avar) · [`COLR`](https://learn.microsoft.com/en-us/typography/opentype/spec/colr) · [`CPAL`](https://learn.microsoft.com/en-us/typography/opentype/spec/cpal) · [`EBLC`](https://learn.microsoft.com/en-us/typography/opentype/spec/eblc) · [`sbix`](https://learn.microsoft.com/en-us/typography/opentype/spec/sbix)
- [WOFF2 Section 5 Table Directory Format](https://www.w3.org/TR/WOFF2/#table_format)
- [Unicode 16.0 Blocks.txt](https://www.unicode.org/Public/16.0.0/ucd/Blocks.txt) · [UAX #29 Grapheme Cluster Boundaries](https://www.unicode.org/reports/tr29/#Grapheme_Cluster_Boundaries)
- [CSS Fonts 4 Font Matching Algorithm](https://www.w3.org/TR/css-fonts-4/#font-matching-algorithm)

### 风险与边界

- 本文档为待实现架构（`planned`）；当前已实现基线归[共享字体、绘制与宿主](references/formats/shared.md)。
- 跨 OS 像素一致性仅在禁用宿主机系统字体，并同时锁定字体字节、WOFF2 解码器、实例参数、引擎、渲染器、DPI 与解码环境时承诺。
- 第三方与系统字体的授权合规由宿主方负责；SDK 仅执行 `fsTypeRaw`/身份核验与诊断，不绕过嵌入限制。
