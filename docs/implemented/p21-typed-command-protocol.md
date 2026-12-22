# P21 MoonBit 命令合同与类型生成

从同一份协议生成四格式公开命令、结果与类型检查。

状态为 `implemented`。功能优先级 P0。依赖 [P20](p20-sdk-package-boundaries.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#2](https://github.com/elliothux/wasmoffice/issues/2)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 起点与边界

从 [XLSX 请求](../../modules/bridge/src/xlsx/xlsx-cell-request.mbt)、[分发](../../modules/bridge/src/xlsx/xlsx-cell-handlers.mbt)、[TS 入口](../../packages/xlsx/src/core/xlsx-command-sheet.ts) 与 [生成接口](../../modules/bridge/src/xlsx/pkg.generated.mbti) 开始。私有请求、字段重命名、运行时默认值和 `Json` 结果不会全部出现在 `.mbti` 中。不能用操作名数量代替类型覆盖。

## 实施批次

### P21.1 证明请求与结果可以配对

1. 在 MoonBit 协议层声明格式、操作名、请求、结果、错误、读写类别、修订要求、附件槽和批处理资格。先做 `queryXlsx`、`replaceXlsx`、`saveXlsx`。协议层只表达数据和校验约束，操作由格式核心执行。将公开声明放入 P20 建立的 `modules/protocol`。由 `modules/sdk` 实现会话与组合操作，bridge 负责传输映射。
2. 明确缺失、显式 `null`、空数组、整数范围、有限浮点、UTF-16 位置、十进制 64 位偏移。附件与输出用有预算的槽号表示。宿主只暴露字节类型。返回结构化错误，保留部件、偏移、阶段和资源。
3. 用 `bun run api` 获取公开类型。新增 `tools/gen-sdk`（分模块 MoonBit 包）读取受支持的类型及同源操作描述。遇到未知类型、重名、结果缺失直接报错。不要从字符串拼接猜测请求和结果。先验证样例 JSON 与实际编码一致，再迁移。

### P21.2 迁移调用方

生成按格式区分的命令联合、结果映射、同步和异步调用签名，保留必要的解码、资源释放、缺区间重试和取消逻辑。`viewportXlsx` 需展开压缩结果，DOCX 布局结果随选项变化。高层组合方法和默认预算放在 MoonBit。显式修订与自动串接不能混用旧修订。

按 XLSX、DOCX、PPTX、PDF 迁移。盘点每个公开操作、内部传输操作和只读查询。每批移除对应手写重复定义并更新调用方。恢复、文件生命周期和字节传输不得自动加入插件或 AI 工具。同步维护加载器 ABI 与构建身份。

### P21.3 防止生成物漂移

新生成器提供只检查模式，按稳定顺序重建并比较。接入既有构建检查。生成文件标注来源。四格式公开命令清单与实际分发逐项核对，未迁移项列为未完成。跨语言产物归 [P44](../p44-language-bindings.md)。

### P21.4 在交付 SDK 前核对公开 API

- 分开保留底层操作与高层业务调用。底层按命令区分结果，高层隐藏字节槽、修订串接、区间重试和预算默认值。生成器输出明确的公开入口清单。Node 和 React 各自保留宿主专属参数，格式语义只维护一份。
- 按 [P20 的调用样例](p20-sdk-package-boundaries.md#p201-从调用方确定接口)固定包名、导入语句、方法名、返回形状、错误码与取消行为。为四格式编写外部调用方的正反例。分别以无 DOM TypeScript、浏览器与 TSX 配置检查。控件与原生文件系统类型不得进入公共数据模型。
- 协议描述与真实编解码逐项核对，按公开清单列出覆盖情况。生产入口不得保留未映射的手写协议分支。只有当声明与运行时一致，才进入 P22、P23。后续对照原始消费代码，不使用临时声明代替真实包。

## 验收标准

- 省略查询范围可成功，显式非法空值按核心拒绝。矩阵不规则、旧修订、越界偏移、附件丢失和预算耗尽均有可识别错误，内容与修订不变。
- 对同一文件从同步和 Worker 查询、修改、撤销并保存。核对结果类型、值、诊断和独立重开内容。错误字段、错误结果配对在类型检查时失败。
- 连续生成两次无差异。人为改动临时生成物或漏配结果时检查失败。运行根目录 `bun run api`、`bun run typecheck`、`bun run build`，再在私有目录执行 `bun run test:p16-core`。新增生成命令在实现时登记到开发说明。

## 已验证结果

- `modules/protocol` 覆盖全部 418 条逻辑操作，其中 355 条 `PublicCommand`、63 条 `InternalTransport`（含四格式各 3 条从 `recovery.mbt` 动态读取的 `recoveryPoint`/`recoveryCheck`/`recoveryAdvance`），按格式和 wire 名称去重为 415 个独立 wire（352 条公开、63 条内部），141 项 `batchable`（XLSX 81/19/31、DOCX 141/15/68、PPTX 61/16/9、PDF 72/13/33）；全部 418 项 `typedRequest: true`，409 项标为 `typedResult: true`（注：含若干 `unknown` 扩展字段，不等同于全部字段均已完成静态收窄），其余 9 项为显式不透明 JSON 别名（DOCX `layout` 与 PPTX 8 项手势操作，`typedResult: false`）。共享传输请求与结果归 `modules/protocol/src/common/transport.mbt`。
- `modules/protocol/src/docx/` 拆分为 `operations-types.mbt`、`operations-core.mbt`、`operations-editing.mbt`、`types-core.mbt`、`types-editing.mbt`、`types-domain.mbt` 与 `results.mbt`；`xlsx`、`pptx`、`pdf` 零 `wasmoffice/formats` / `wasmoffice/layout` 依赖，保留 `protected`、`extend`、`append`、`type` 等 wire 字段重命名、`PdfPageRef`（`string | number`）、共享 wire 的字面量判别覆盖（`previewInk`/`insertInk`/`eraseInk` 的 `action` 与 `imageSource`/`imageBytes` 的 `header`）、直接与嵌套附件元数据（`createXlsx`/`openXlsx`/`importXlsxDelimited`/`startXlsxReader` 的 `randomSeed`、`setDocumentProtection.passwordSalt`、`saveEncryptedPdf.bytes`、`editPptxObjects` 的 `change.{bytes,poster,header}`、`editPptxSlides` 的 `change.bytes`、`editPicture` 的 `picture.bytes`、`setWatermark` 的 `value.image.bytes` 与 `replacePptxObjectImage` / 低层 PPTX 统一的 32 MiB 限制）及修正后的 `access` 标签（`selectDocx`/`selectAllDocx`/`addImage` 为 `Mutating`，`releasePdfView` 为 `Lifecycle`）。
- `tools/gen-sdk` 已按解析、验证、输出拆分为 `parse.mbt`、`verify.mbt`、`emit.mbt`、`main.mbt`（每个文件 ≤ 1000 行），精确校验 `sdk-release.json` 正整数 ABI 与 `modules/protocol/src/common/scalars.mbt` 的 `AbiVersion` 常量，剥离行注释并按每行全部匹配动态解析 `modules/bridge/src/common/recovery.mbt` 恢复操作列表（含重复与未闭合引号校验），扫描全部 `operations*.mbt`、`.mbti`（`pub using`、`pub type`、`pub(all) type` 与多行 `#derive(...(fields(...)))` 重命名）及 Bridge `_handlers` Map，按操作双向精确校验嵌套附件路径集合（覆盖 `editPptxObjects`、`editPptxSlides`、`editPicture`、`setWatermark`）、校验各格式与 `common` 孤立结构，并由 `decode` 驱动结果映射（`DirectOutputBytes` 生成 `Uint8Array`，`sceneSlot` 解码为 `flatScene: ArrayBuffer`，`rasterHeaderPdf` 标注 `OutputBytesField("bytes")`）。
- 生成 `packages/wasm/src/protocol-manifest.generated.ts` 及四格式 `packages/{xlsx,docx,pptx,pdf}/src/core/protocol.generated.ts`；`*.generated.*` 仅豁免 1000 行硬上限（由 `check:lines` 与 `.oxlintrc.json` 强制执行），仍完整受 `oxlint` 其余规则校验。
- 核心入口中 `packages/{docx,xlsx}/src/core/{docx-command,xlsx-command}.ts` 使用命令表参数类型检查，`packages/{pptx,pdf}/src/core/{pptx-command,pdf}.ts` 使用分发式 `CommandFor` 断言（显式拒绝 `never`），四格式合计对 295/355 项公开操作做方向性请求检查（不单独证明所有可选字段完全等价，排除需参数转换、默认值填充或扁平化的 60 项包装操作）；`savePdf.maxBytes` 已同步到手写 `PdfCommand`，PDF 在直接检查基础上额外启用双向字段集合与可选性一致性检查（`splitPdfPage`/`splitPdfPageGrid` 仅排除 wire 侧保留 `Json?` 以返回 `invalid-page` 的 `page` 字段）；`test-lab/tests/unit/p21-protocol-generator.test.ts` 在隔离临时副本运行写模式与漂移篡改检测，并在外部消费配置中启用 `strict: true` 与 `exactOptionalPropertyTypes: true`（含 5 项共享 wire 判别负例）。
