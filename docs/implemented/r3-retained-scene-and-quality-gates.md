# R3 保留场景渲染、按需媒体恢复与差分质量门禁

状态：`implemented`。DOCX、XLSX、PPTX、PDF 共用增量编辑与保留场景。CSV、TSV 导入后复用工作簿路径。浏览器范围为 Chrome/Chromium。当前 API 与预算见[格式合同](../references/formats.md)。

## 编辑与渲染

| 阶段 | 已实现 |
| --- | --- |
| S1 状态订阅 | `EditorStore` 按职责跟踪版本。界面用 `useEditorSlice` 订阅所需切片，用 `useTargetDraft` 管理当前编辑对象的草稿。 |
| S2 协议与调度 | ABI 19 的 `dispatchFrame` 在一次文档 Worker 往返中提交编辑并返回绘制帧。Worker 按 `interactive`、`viewport`、`background` 三条队列调度。栅格由绘制端消费。 |
| S3 输入与无障碍 | 交互会话在拖动期间更新主线程叠层，结束时原子提交。可见区域的无障碍节点按稳定身份复用。 |
| S4 保留场景与合成 | MoonBit 直接输出 `FlatSceneBuffer`，区域目录索引语义节点、包围盒、内容哈希和绘制字节。合成分为静态底图、局部更新和交互叠层三层。Worker 用双 `OffscreenCanvas` 保存底图并更新脏区，主线程绘制交互叠层。 |
| S5 局部编辑 | 核心复用未改的源部件和布局片段。PPTX 复用同页未改对象，DOCX 复用未改段落和分页结果，XLSX 按依赖重算，PDF 复用页面底流。Worker 合并脏区并跳过无关指令。规模门禁覆盖固定视口内的局部编辑，其他布局及结构变更可触发更大范围的处理。 |

## 媒体、区间读取与恢复

- 打开文档时，无需等待全量媒体解码。对象框、裁剪、缩放和设备像素比决定显示采样尺寸。单资源失败时保留原位置并显示占位，其余内容可继续绘制。[图片显示采样](../references/formats/shared.md#图片显示采样)
- 大型 PPTX 可用 `RangeSource` 打开并替换图片。Worker 在提交和记入历史前补齐所需字节。原格式保存按段校验并原样写回未改条目的压缩记录，输出仍为完整文件字节。[OOXML 按区间读取](../references/formats/shared.md#ooxml-按区间读取)
- 局部不支持的效果保留可绘内容、源数据及编辑保护。例如，含缩放外阴影的 PPTX 文字运行保留正文和基本样式，并报告近似。视图故障可重试恢复，提交与历史仍由权威会话维护。当前会话也可另存已有原格式快照。Worker 完全丢失时，另存以最近保留的快照为准。[默认 UI 与编辑宿主](../references/formats/shared.md#默认-ui-与编辑宿主)

## 差分质量门禁

- `test:visual-diff`、`test:chaos-edit`、`test:perf-gate` 和 `audit:corpus` 可独立运行，分别覆盖视觉对照、编辑与故障恢复、局部编辑规模与资源成本，以及本地语料审计。
- SDK、ONLYOFFICE `x2t` 和沙箱中的 LibreOffice 共用八个锁定字面。比较副本归一非主题显式 OOXML 字体，原件单独检查 `save(0)` 字节不变。页级 `fontParity` 使用参考 PDF 实际用字和嵌入证据，与 SDK 字形数解耦。参考几何重合低或字体有分歧时，空白前景和显著偏色检查仍生效。[测试说明](../references/testing.md#独立执行档)

统一账本按 SHA-256、生产工具、特征及验证层级索引样本。分级降级及恢复证据见[兼容性矩阵](../references/compatibility.md#当前证据账本)，视觉结论按页面和操作记录。更广的生产工具和开源语料覆盖归 [P15–P19](../references/roadmap.md#后续阶段与顺序)。
