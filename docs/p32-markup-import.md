# P32 Markdown 与 HTML 文件导入

打开标记文件，编辑并另存为 DOCX。

状态为 `planned`。功能优先级 P2。依赖 [P10](implemented/p10-docx-core.md)、[P15](implemented/p15-streaming-runtime-and-recovery.md)、[P26](implemented/p26-unified-document-api.md)。对应 [#7](https://github.com/elliothux/wasmoffice/issues/7)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与范围

现有 [Markdown](../modules/formats/src/docx/markdown-input.mbt) 与 [HTML](../modules/formats/src/docx/html-input.mbt) 是粘贴入口。参照 [CSV/TSV 文件](../packages/react/src/xlsx/file.ts)与[确认副本](../packages/ui/src/file.ts)处理导入身份。支持 `.md`、`.html`、`.htm` 的 UTF-8 文本。输出复用 DOCX 原生保存和已支持的导出。无原格式覆盖保存。

### 实现归属

在 `modules/formats/src/docx` 生成候选包，`modules/bridge/src/docx` 传入源字节和限制。格式包处理无 UI 调用和 Worker。React 文件适配器仅决定导入标识、标题和保存目标。沿用 `packages/react/src/<format>/file.ts`。接入 P26 的识别与风险报告。普通文本存在歧义时由用户明确选择导入方式。

## 实施批次

1. **P32.1 识别与限额**。普通文件、字节和显式类型走同一入口。先检查字节预算，严格解码并去除 UTF-8 BOM，检查字符、嵌套、节点和图片预算。声明类型冲突、损坏编码、二进制冒充文本时给出原因。不要把扩展名未知的文本自动认作 Markdown。
2. **P32.2 构建候选文档**。从粘贴流程抽取已有转换器。核心将支持的标题、段落、强调、列表、链接、表格映射到新文档。清除活动内容，限制 URL 和内嵌数据，禁止自动获取网络和本地资源。按定位报告跳过或降级的元素。若无可展示内容则拒绝替换。
3. **P32.3 统一入口**。接通同步、Worker、文件选择、拖放和显式打开。成功后标为 `imported`，首个撤销不能删除整个导入内容。文件名换为 `.docx`，原句柄不能作为保存目标。导入完成但未另存时提示离开风险。恢复键绑定源身份、导入选项与构建。另存后才建立新保存基线。

## 验收标准

| 输入与操作 | 独立预期 |
| --- | --- |
| 中英混排、表格、列表与链接各一份 MD 和 HTML | 检查段落顺序、表格行列、链接目标和明确的降级诊断。首次编辑撤销回导入状态 |
| 含脚本、事件属性、外链图片和本地文件地址 | 无执行、外发或读盘。危险目标未写入输出关系 |
| 超限、截断 UTF-8、导入中换文件或取消 | 原会话、选区及未保存修改不变，迟到回执不替换新文档 |
| 导入后编辑、终止 Worker、恢复、另存、重开 | 源字节不变。独立 ZIP/XML 核对正文、关系与媒体，重开保留新编辑 |

扩展私有 `docx-markdown.spec.ts`、`docx-html.spec.ts`、`docx-html-table.spec.ts` 和受影响的生命周期用例。普通 DOCX 不额外加载导入器。压缩包与其他编码交给 [P42](p42-external-importers.md)。
