# P42 按需导入器与外部格式

按格式加载导入器，区分预览、可编辑内容与损失。

状态为 `implemented`（工作树已验证，未发布）。功能优先级 P2。依赖 [P24](implemented/p24-sdk-local-delivery.md)、[P32](implemented/p32-markup-import.md)。对应 [#7](https://github.com/elliothux/wasmoffice/issues/7)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与范围

扩展 P26 统一识别、能力和保真风险报告。复用 [P32](implemented/p32-markup-import.md) 的导入身份与另存流程。首个独立模块交付 ODT，再逐个格式扩展。原件始终只读。识别、嵌入预览、语义导入与目标格式保存分别登记。不同文件族不能互相代替验收。

### 实现归属

容器、安全上限与共享编解码归 `modules/core`，独立文件族转换归 `modules/importers/src/{common,odf,xml-packages,publication,legacy,iwork}`。格式 Worker 调度识别和资源加载。目标会话承担最后的保护检查、编辑与保存。

## 实施批次

### P42.1 分发与 ODT

1. 由核心检查魔数、容器目录、媒体类型和根元素。扩展名只作提示。容器加密、歧义和超限时保留原会话。拒绝目录穿越、重复路径、循环关系和隐式外部引用。嵌套解压、对象数量、像素、时间和输出字节共用累计预算。
2. [P24](implemented/p24-sdk-local-delivery.md) 的资源清单增加按版本绑定的 `<family>-import.wasm`。Worker 只加载匹配的导入器。原生宿主按构建选项接入相同 MoonBit 代码。先用有界目标包字节或区间源和诊断跨模块，复用目标核心打开、校验和恢复。禁止传递内部对象指针或全量扁平文档模型。
3. 从 `content.xml`、`styles.xml`、清单和包内图片读取 ODT 的标题、段落、列表、表格与样式继承。输出 DOCX，列出降级的页样式、未知对象与跳过的资源。先验证编辑与另存，再加模板分支。

### 按文件族继续交付

| 批次 | 输入与目标 | 关键工作和独立检查 |
| --- | --- | --- |
| P42.2 XML 包 | ODT/OTT、ODS/OTS、ODP/OTP → 对应 OOXML，HWPX → DOCX，VSDX → PPTX | 限制重复行列展开，区分数值和显示格式。按 [OpenFormula](https://github.com/ONLYOFFICE/core/blob/3250a848ee4ef20c2fb8c38dc86350ec579124b8/OdfFile/Formulas/formulasconvert_odf.cpp#L527-L548) 转换文本公式。核对模板另存、页序、图层、连接线与主题 |
| P42.3 出版与邮件 | EPUB、MHTML、EML → DOCX 或显式预览 | 按 OPF spine 顺序解析章节，复用 HTML 清理。校验 MIME、字符集、内嵌资源与附件限额。禁止远程追踪图片 |
| P42.4 旧版与二进制 | DOC、XLS、PPT、XLSB、RTF、Office 2003 XML、HWP、MSG → 对应 OOXML | 扩展[复合容器](../modules/core/src/archive/compound.mbt)的目录与普通流访问，保留加密 Office 入口。区分 OLE2、ZIP 和独立文本。分别解析 BIFF8/12、共享字符串与公式令牌。核对跨表引用、缓存值、页序及嵌入资源。MSG 复用邮件清理。宏只诊断，不执行 |
| P42.5 iWork | Pages、Numbers、Keynote → 内嵌 PDF 预览或对应 OOXML | 仅在存在有效预览时启用 PDF 阅读。可编辑路径独立验证 IWA 分块、Snappy 限额、消息长度与对象引用。Numbers 按表映射工作表并保留来源标识。核对故事区、图形与媒体 |

新依赖先核实来源、许可、版本、摘要和解码上限。格式依据优先使用 [ONLYOFFICE 转换入口](https://github.com/ONLYOFFICE/core/blob/3250a848ee4ef20c2fb8c38dc86350ec579124b8/X2tConverter/src/ASCConverters.cpp)与独立原件。新格式通过一批再登记一批。

## 验收标准

- 每种声明支持的格式至少覆盖真实正向、未知结构、损坏或超限输入。固定原件和独立内容预期。核对文本、表格或页序、图片及公式，执行一次编辑、撤销、另存和独立重开。预览成功不计可编辑。
- 测缺失模块、版本不符、中途切换、导入失败与源文件不可用。保留原件、旧会话和未保存修改。损失报告能定位原对象，无法确认的公式不得冒充已重算。
- 普通四格式打开不请求导入模块。单格式引擎保持 P15.1 的 16 MiB 上限。分别记录导入器体积与运行峰值。

## 交付与验证记录

- 实现模块：`modules/core/src/archive/compound.mbt`、`modules/core/src/probe/ext-{zip,text}-probe.mbt`（新增 23 种 `ProbeFormat`）、`modules/importers/src/{common,odf,xml-packages,publication,legacy,iwork}/`、5 个独立 ABI 19 入口 `modules/ffi-wasm/src/importer-*/` 及原生 `WASMOFFICE_FORMAT_IMPORTER = 5`（`modules/ffi-native/src/importer-bridge.mbt`）；TS 层位于 `packages/wasm/src/{assets-manifest,importers,inspect}.ts`、`packages/node/src/importers.ts` 与 `packages/react/src/probe-source.ts`。
- 最终优化体积（`moon-wasm-opt -Oz`，全部 `custom=0` 宿主导入，普通四格式引擎均低于 16 MiB）：
  - `inspect.wasm`: 264,135 B（0.25 MiB）
  - `odf-import.wasm`: 255,612 B（0.24 MiB）
  - `xml-packages-import.wasm`: 224,069 B（0.21 MiB）
  - `publication-import.wasm`: 217,175 B（0.21 MiB）
  - `legacy-import.wasm`: 331,678 B（0.32 MiB）
  - `iwork-import.wasm`: 194,047 B（0.19 MiB）
- 验证结果（工具：`moon 0.1.20261218`、`bun 1.5.0`、`xmllint 20914`、`unzip`、`Chromium 153.0.8010.12`）：
  - MoonBit 单测：`core/archive` 10/10、`core/probe` 13/13、`importers/common` 4/4、`importers/odf` 5/5、`importers/xml-packages` 2/2、`importers/publication` 4/4、`importers/legacy` 8/8、`importers/iwork` 4/4、`ffi-native` 3/3 通过。
  - 集成测试：`test-lab/tests/integration/p42-external-importers.test.ts` 16/16 通过（963 断言，分拆重构后复跑仍全过），覆盖全部 23 格式正向转换、`unzip -tq`、`xmllint`、目标 SDK 打开、15 条编辑/撤销/另存/重开链路、iWork 预览与可编辑分支及恶意/损坏/超限/加密/SHA-256 不符矩阵。
  - 浏览器 E2E：`p42-external-importers.spec.ts` 6/6 通过，确认普通四格式零 `*-import.wasm` 请求且外部格式仅按需加载匹配家族。
- 已修复问题：`modules/core/src/probe/ext-zip-probe.mbt` 补齐 OASIS `manifest:1.0` 命名空间 URI；`modules/importers/src/xml-packages/hwpx.mbt` 补齐 `content.hpf` `<package>` 根元素校验；`packages/react/src/index.tsx`（现 `probe-source.ts`）修正只读 iWork PDF 预览 `imported: !isPreviewPdf`；`tools/build-example.mbtx` 同步复制 `asset-manifest.json` 及 5 个导入器。
- 未覆盖范围：样本由测试脚本按规范独立构造，未覆盖真实办公软件生成的复杂闭源大型语料与宏转换。
