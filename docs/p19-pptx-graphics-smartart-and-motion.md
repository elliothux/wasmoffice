# P19 PPTX 复合几何、SmartArt、文字特效与放映动画

状态为 `planned`。当前静态输出、编辑和放映范围见 [P12](implemented/p12-pptx-core.md) 与 [PPTX 格式合同](references/formats/pptx-editing.md)。

## 用户结果与范围

- 用户能编辑复杂图形、流程和组织图、文字效果以及内嵌表格驱动的复合图表，保存后在独立工具中重开。
- 用户能放映带 Morph、曲线路径和复杂触发器的演示稿，保存排练计时，并输出整稿 PDF 或可打印讲义。
- 缩略图、编辑画布、放映与 PDF 使用同一目标几何。媒体和动画的静态输出沿现有封面与已提交状态。

## 代码归属与参考

`modules/layout` 计算形状引导、路径、文本效果和图表几何。`modules/formats/src/pptx` 维护对象身份、SmartArt 关系、图表缓存、时间树和原包写回。内嵌工作簿继续复用 XLSX 核心。`packages/pptx` 负责命令接入、放映时钟、输入触发、预览和讲义控件。

参考 `references/onlyoffice/DocumentServer/sdkjs/slide`、`common/Drawings/Format` 与 `references/libreoffice-core` 的独立整稿。`references/genoffice/apps/slides` 提供编辑、播放和排练的交互依据。[ONLYOFFICE Slide](https://github.com/ONLYOFFICE/sdkjs/tree/b2f0aa1d5ca8c82e827ff3af6577d8edf913a2e7/slide) · [GenOffice Slides 操作入口](https://github.com/genspark-ai/genoffice/blob/5eab98adc8d0ebf6ecea687e42400a791ef58d64/apps/slides/src/renderer/components/Ribbon.tsx)

## P19.1 预设几何、自定义路径与连接符

- 接入完整 187 种预设几何与 `custGeom` 自定义路径引导公式。支持布尔并集、交集、差集和剪除，并按障碍和连接点计算连接符路径。
- 核对几何基准、角度/缩放变换、分组和退化路径，验证手柄、命中、锚点与独立工具重开。无法解释的路径保留源和诊断。

## P19.2 原生 SmartArt

- 解析列表、流程、循环、层级及组织结构图的模型和布局。节点增删改后重新布局并同步 DrawingML 缓存形状。重新导入时核对缓存与数据关系。
- 验证节点身份、布局、文本编辑、撤销重做和安全保存。针对复杂内容保护未支持布局和关系，并记录静态导出表现。

## P19.3 图形与文字特效

- 接通文字渐变/图片填充、描边、发光、柔化边缘、映像和内阴影。支持基础三维旋转、棱台斜面投影近似、图片按形状裁剪及完整重着色参数。
- 用固定字体与色彩设置分别核对编辑画布、缩略图、静态 PDF 和重开，说明近似效果。检查文字选区和命中位置仍按原场景变换。

## P19.4 复合图表与工作簿联动

- 支持组合双轴图表、瀑布图和漏斗图。用户修改内嵌 XLSX 后，刷新图表数据、样式与缓存并保留源关系。
- 核对各轴量程、数据系列、空值与标签。验证联动、撤销、整稿输出和独立重开后的内嵌工作簿。

## P19.5 放映、讲义与整稿验收

- Morph 按稳定对象身份及邻页属性匹配对象并插值。实现曲线路径动画、复杂事件触发器、排练计时回填和讲义打印布局。
- 验证进入、回退、跳页、重复触发、放映结束后的时间与资源回收。静态输出检查所有页面和讲义页序，媒体与动态效果另测放映。
- 从 `references/libreoffice-core` 的 `sd/qa/unit/data/pptx` 433 份中选多页原件，补 C0.2/C0.3 的整稿覆盖。`chart2/qa/extras/data` 的 41 份 PPTX 可补图表组合。[LibreOffice PPTX 原件](https://github.com/LibreOffice/core/tree/2821d29a87b28785d74fa64d975465e4c99d4416/sd/qa/unit/data/pptx)
- 复用 `references/Open-XML-SDK` 的复杂几何、文字、`animation.pptx` 和 `mediareference.pptx`。从 `references/apache-tika`、`openpreserve/format-corpus`、`python-pptx` 与固定导出补 Keynote、Google Slides、WPS、LibreOffice 及脚本工具整稿。[P15 容器语料](p15-streaming-runtime-and-recovery.md#p155-ooxml-容器与鲁棒性验收)
- 保证不少于 100 份去重的 PPTX 上游原件通过锁定字体的视觉对照和整稿 PDF 门禁。对可编辑样本另验历史、源保留与独立保存重开；按生产工具、幻灯片和操作登记结果。[语料管理](references/corpus.md)
