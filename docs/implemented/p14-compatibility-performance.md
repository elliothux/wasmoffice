# P14 兼容与性能

状态：`implemented`。已完成选定的七个兼容批次及一个性能优化，覆盖 12 份上游原件、一份从 PDF.js 向量派生的 `smask-matte.pdf`，以及独立 CMap、RGBA 向量。

用户能在指定 DOCX、XLSX、PPTX、PDF 输入中完成打开、编辑、精确撤销/重做、保存重开和相应输出。Office 行为优先对齐 ONLYOFFICE。此处保留已交付范围；更广真实文件的证据与缺口归[兼容性矩阵](../references/compatibility.md)，[C0](c0-real-file-compatibility.md) 已完成首批登记范围，更广语料继续按 [P15–P19](../references/roadmap.md#后续阶段与顺序)补齐。

## 兼容交付

| 批次 | 输入与操作 | 已实现结果 |
| --- | --- | --- |
| P14.1a XLSX 共享公式 | `Shared_formulas.xlsx`、`basic.xlsx`：修改单元格并重算 | 展开公式保留运算符和括号；依赖失效后值正确，tint 与视图缩放可读 |
| P14.1b XLSX 删行引用 | `RangesReferencesOverDeletedRows.xlsx` 删除 8:13 行；`refupdate.xlsx` 删除第 5 行 | 更新受影响公式、表格及筛选范围；保留已识别的工作簿元数据和行属性 |
| P14.2a DOCX 分栏符 | `tdf153592_columnBreaks.docx`：解除无密码表单保护，在 `abc` 后输入 ` P14` | 两个分栏符及两个逻辑文本框保留；AlternateContent 只显示一个分支，源分支完整；保护与输入分别进入历史 |
| P14.2b DOCX 嵌套与框架 | `tdf134569_nestedTable.docx` 内表文字改为 `P14`；`tdf104394_lostTextbox.docx` 首段追加 ` P14` | 内表保留真实层级、顺序及单元格身份；段落框按原生分组、锚点、避让和裁剪显示 |
| P14.3a PDF 文字与几何 | `cropped_text.pdf`、`font_matrix.pdf`、`rotated_text_90.pdf` 及 CMap 五组向量 | 分开保留源全文与裁剪后可见范围；选择、复制、搜索及输出使用组合变换；区分 Unicode、CID、零值和缺失映射 |
| P14.3b PDF 图像组合 | `smask-matte.pdf` 及 RGBA 缩图向量 | 解码 ASCIIHex、SMask 和 Matte，保留透明度；alpha 加权缩图严格输出 `[0,204,51,128]` |
| P14.4a PPTX 自动适配 | `testShapeAutofit.pptx`、`font-scale.pptx`：原生文字编辑与输出 | 保留原生适配及无编辑源；实现缩放、行距、主题字体颜色、单词字偶距和溢出规则，编辑后按原生步长重算 |

各案均检查指定内容、原生输入或公开结构命令、精确历史、独立 XML/对象结构与新会话重开。布局案例比较实际 Canvas 和导出 PDF，未改动的部件与资源保持完整。失败操作和超预算输入保留文档、revision 与历史，并能继续操作。

五份 DOCX/PPTX 原件及编辑状态使用 ONLYOFFICE 10.0.0-169、冻结 Arimo 四种字形和 Poppler 144 dpi 参考。PDF 文字使用冻结 PDFium Tinos/Arimo、Poppler 25.03.0 和隔离 Fontconfig。几何、文字、像素及源结构分别核对，沿用冻结容差。

`font-scale.pptx` 的 32 pt × 85% 按 ONLYOFFICE 10 的规则取整为 **27 pt**。2026-11-08，用户确认统一采用该规则。原生 27 pt PDF 用于当前验收；27.2 pt 的十倍单位精度参考作为历史证据保留。

共同修复还覆盖 Word 段落标记字体、字偶距阈值和行隙；PPTX 视频首帧就绪；XLSX 范围草稿归属，以及后台 Worker 回复期间的原生滚动保留。

## 性能结果

P14.P1 优化 DOCX 首次布局。共享布局核心复用同一行在测宽后立即绘制时的塑形结果，仅保留一项。下一次塑形调用消费或失效该结果；字体加载、错误和关闭会清理它。字体回退、诊断、轮廓和最终几何仍执行原有检查。

2026-10-29，在同机 Linux x64、固定 CPU 4、Node 24.21.0 下测量公开核心调用及 JSON 桥接。A、B 使用相同冻结 JS 桥接、不同发布 Wasm。`--no-liftoff --no-wasm-lazy-compilation` 在计时前完成优化编译，`--expose-gc` 在样本间回收；初始化、独立检查及回收均在计时区间外。

每侧 5 次预热，20 对 A/A 校准后冻结噪声和回退预算，再交替 AB/BA 采集 20 对。五项校准均可靠，450 个样本的布局、保存、历史与重开检查全部通过。

| 操作 | A 中位数 | B 中位数 | 判定 |
| --- | --- | --- | --- |
| 4096 字符、17 页首次布局 | 56.91 ms | 40.07 ms | 降低 29.6%；16.84 ms 降幅超过 8.43 ms 校准噪声 |
| 同输入重复布局 | 11.98 ms | 13.21 ms | `within-budget` |
| 同输入 PDF 导出 | 49.84 ms | 57.13 ms | `within-budget` |
| 既有 P4 输入首部编辑 | 3.22 ms | 3.04 ms | `within-budget` |
| 既有 P4 输入尾部编辑 | 2.09 ms | 2.16 ms | `within-budget` |

回退预算沿用既有算法，未按结果调整。未提速的字体映射候选和校准不可靠的尝试完整保留。以上仅说明已就绪 Node 核心调用；浏览器输入延迟、启动耗时及 JS heap、RSS、WasmGC 峰值未测量。

## 验证与边界

修复后重新执行未筛选的 `bun run test`。冻结运行 `1793305184836` 的 **2749 项全部通过**：1766 核心、150 单元、13 集成、23 安装包消费、797 浏览器执行，零失败、阻塞及不确定。运行器实际生成完整资格指针，原始报告与源码快照保留。

该完整运行绑定优化前 A。优化后 B 已通过构建、接口、公开静态检查及 132 项布局核心检查，另通过 13 条 Chromium 定向流程（Office 原件、字体切换/回退、双向文字及预算拒绝后恢复），性能样本另验证完整几何、输出、历史和重开。最终源码对应 B 和随后文档更新，完整运行的源码 hash 不冒用到 B。

当前 API、保真与保护上限归[格式合同](../references/formats.md)和 [SDK 合同](../references/sdk.md)。未知工作簿扩展、旧格式、加密、复杂继承和长尾效果仍按既有合同处理。普通 PDF 裁剪不承担脱敏语义。验收只覆盖声明的样本、操作及 Chromium 环境。

## 首轮素材与环境

私有 `test-lab/cases/p14-*.json` 保存原件、来源、许可和独立预期；`cases/p14-current.json` 记录当前交付、冻结完整运行、优化源码及各次测量证据。素材准备和恢复入口归[测试说明](../references/testing.md)，来源管理归[语料管理](../references/corpus.md)。

P14.0 的素材身份、环境、离线检查、隔离恢复和篡改拒绝均已通过。准备结果与实际 SDK 结果分别记录；完整运行及性能原始结果保留各自的源码和产物身份。
