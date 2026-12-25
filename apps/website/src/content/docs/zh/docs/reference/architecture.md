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
- P25–P31 依次推进大表、统一入口、无 DOM 绘制、结构化提取、运行时嵌入、npm 消费验证与视口交互。
- P32–P36 覆盖标记导入、模板、原子事务与插件、比较和 AI 审阅。
- P37–P44 覆盖 CLI、Rust 绘制、Agent 工具、宿主服务、PDF 签名、外部格式、自定义函数与对象、多语言绑定。
- P45 研究客户端适配。P46–P52 的协作能力仍在规划。
- P46–P47 先验证 CRDT 并发合并，再接入客户端和服务端 SDK。P48–P50 分别覆盖 XLSX、DOCX、PPTX 以及 PDF 批注与表单。
- P51–P52 规划多人选区、冲突处理、服务部署与版本恢复。
