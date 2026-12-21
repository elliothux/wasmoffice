---
title: 架构与多语言路线图
description: MoonBit 核心与宿主职责分工、渲染管线以及从 WasmGC 到多语言原生绑定的演进路线。
---

## 核心与宿主分工

wasmoffice 遵循“**文档逻辑尽可能归 MoonBit，平台适配保持薄层**”的原则：

| 层次 | MoonBit / WASM 核心 | TypeScript / 宿主 |
| --- | --- | --- |
| 文件与模型 | ZIP/OPC、XML、权威状态、对象标识 | 输入字节获取、输出保存 |
| 编辑与计算 | 命令语义、公式依赖图、撤销重做 | 采集事件并转换为命令 |
| 排版与绘制 | 字体塑形、分页、命中、编码 `FlatSceneBuffer` | Canvas / OffscreenCanvas 执行绘制、位图解码 |
| 平台与 UI | — | DOM、IME 生命周期、剪贴板、无障碍、Shadow DOM 外壳 |

## 渲染与传输路径

四个格式均由 MoonBit 直接编码 `FlatSceneBuffer`（含语义节点标识、脏区边界与指令偏移）。Worker 内使用 `OffscreenCanvas` 栅格化静态底图与脏区，主线程叠层绘制光标与选区，避免整页重绘。

## 多语言与外围路线图

- **已完成核心基线**：P0–P24、C0、R2/R3 已完成各自声明范围，四格式 Web SDK 与 Node.js SDK 已可本地消费。
- **数据与文档增强**：P25（XLSX 大表回访与流式保存）、P26（Markdown/HTML 导入）、P27（DOCX 文档比较）。
- **AI 与协作**：P28（原子批量与插件）、P29（本地审计与 AI 修改审阅）、P32 / P42（事务同步与并发合并）。
- **跨语言与发布**：P33（native CLI）、P34（原生绘制宿主）、P35（正式发布与托管资产）、P40（Go / Rust / Python / Swift 绑定）。
