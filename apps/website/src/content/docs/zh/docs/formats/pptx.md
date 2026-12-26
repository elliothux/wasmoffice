---
title: PPTX 演示文稿
description: PPTX 主题与母版继承、复合几何图形、文本框编辑、幻灯片放映与静态 PDF 导出。
---

`pptx.wasm` 负责主题继承、幻灯片对象模型、文本与变换、命中测试以及绘制批次生成。编辑页与放映页复用同一核心与图片资源缓存。

## 支持的核心能力

- **页面与设计**：母版与版式继承、新建/排序/隐藏幻灯片、背景与主题样式。
- **对象与内容**：文本框、复合几何图形、图片、表格与图表，支持本地拖拽预览并在松手时提交事务。
- **放映与输出**：基础幻灯片放映模式、静态 PDF 输出与讲义导出。
- **缩略图更新**：受影响的幻灯片缩略图在 Worker 空闲间隙异步更新，不阻塞主编辑输入。

## 接入入口

- React：`@wasmoffice/react/pptx`（`PptxEditor` / `mountEditor`）
- 无框架 Web：`@wasmoffice/pptx/web`
- 无头 Worker：`@wasmoffice/pptx/headless`（`PptxWorkerSession`）
- Node.js：`@wasmoffice/node`（`Pptx`）

体验示例：[产品演示文稿编辑器](/zh/examples/pptx/product-pitch/)。

## 当前边界

- 旧版 `.ppt` 二进制文件支持通过按需 `legacy-import.wasm`（P42）尽力导入；部分复杂过渡动画与音视频编解码不在当前支持范围内。
- 自定义嵌入对象（P43）与实时对象/幻灯片协作（P50）均为按需启用。
