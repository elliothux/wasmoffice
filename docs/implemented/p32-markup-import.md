# P32 Markdown 与 HTML 文件导入

打开标记文件，编辑并另存为 DOCX。

状态为 `implemented`（工作树已验证，尚未发布至 npm；`sdk-release.json` 仍为 `0.0.2` / ABI `19`）。功能优先级 P2。依赖 [P10](p10-docx-core.md)、[P15](p15-streaming-runtime-and-recovery.md)、[P26](p26-unified-document-api.md)。对应 [#7](https://github.com/elliothux/wasmoffice/issues/7)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 已实现范围

- **识别与限额（P32.1）**：在 `modules/formats/src/docx/markup-import.mbt` 与 `modules/bridge/src/docx` 实现统一 `importDocxMarkup` 入口。严格校验 UTF-8 并去除 BOM，强制字节/字符/嵌套/节点/图片限额，拒绝无效 UTF-8、伪装二进制、类型冲突、空内容与歧义纯文本。
- **候选构建与安全净化（P32.2）**：复用 `moonbit-community/cmark@0.4.12`（启用 `locs=true` 输出定位诊断）与 `moonbit-community/html@0.2.1`；将标题、段落、强调、列表、链接、表格与内嵌合法 PNG 映射为原生正文片段。剥离脚本、事件属性、`javascript:`/`file://` 危险链接与外链图片，零网络抓取并返回带位置的降级诊断。
- **统一入口与导入身份（P32.3）**：接入 Node SDK、Worker、React [file.ts](../../packages/react/src/docx/file.ts) 文件选择/拖放/显式打开。导入成功后标为 `imported`，重写显示名为 `.docx`，禁止覆盖原标记文件路径；未另存离开时提示确认，恢复键绑定源身份与导入选项。普通 DOCX 不额外加载导入 chunk。撤销遵循单调修订（导入 `0 ->` 编辑 `1 ->` 撤销 `2`，`canUndo: false, canRedo: true`），内容与字节回到导入基线。

## 验证结果（2026-12-23）

环境：`Linux 6.18.65 x86_64`、Node `v26.15.1`、Bun `1.5.0`、Playwright `1.63.0` Chromium。

- **Bun 集成测试**：`tests/integration/p32-markup-import.test.ts`（6/6 通过）：中英混排 Markdown/HTML/HTM、表格/列表/链接/PNG、诊断定位、危险内容零抓取、资源上限精确边界、非法输入拒绝、源字节不变与禁止覆盖原路径。
- **浏览器用例（Chromium）**：
  - `docx-markdown.spec.ts`（3/3）：文件导入重命名、净化、撤销基线、Worker 终止恢复、另存 DOCX、取消或切换中保留脏状态并触发 `Discard` 确认、普通 DOCX 不加载额外 chunk。
  - `docx-html.spec.ts`（3/3）：HTML/HTM 导入净化、零外发请求、撤销基线、Worker 终止恢复、另存与重开核对 XML/关系/媒体。
  - `docx-html-table.spec.ts`（2/2）：HTML 表格合并单元格、重复表头、尺寸、媒体、撤销基线与恢复往返。

## 边界与未验证项

- 仅支持 UTF-8 `.md`/`.html`/`.htm`；压缩包与其他编码/外部格式归 [P42](../p42-external-importers.md)。
- 尚未执行 `git commit`、`git push` 或 npm 新版本发布。
