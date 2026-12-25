# P45 多框架与原生客户端适配

验证自定义元素及候选桌面和移动宿主。

状态为 `completed`（研究原型已完成：`web-element` 在 Chromium 验证通过；GPUI 与 Flutter 结论均为 `defer`，仅做无头 Linux 验证）。功能优先级 P2。依赖 [P23](implemented/p23-web-commands-and-react.md)、[P29](implemented/p29-runtime-embedding.md)、[P31](implemented/p31-viewport-interaction.md)，原生另需 [P38](implemented/p38-native-raster.md)。对应 [#3](https://github.com/elliothux/wasmoffice/issues/3)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 研究目标与决策

基于 P29 的宿主探测和嵌入记录，先验证跨框架封装能否复用现有界面。GPUI 和 Flutter 属于候选宿主，按 [SDK 边界](references/sdk.md) 单独评估嵌入需求。当前浏览器验收仍为 Chromium。研究结果应给出可复用组件、必须由宿主承担的工作和是否继续的证据。完整客户端开发与分发另行确定范围。

### 实现归属

Web 原型以 [编辑器挂载](../packages/ui/src/editor.tsx)与[交互会话](../packages/web-core/src/interaction-session.ts)为参照。原生试验分别隔离在对应示例宿主。原型不进入默认 SDK 的依赖树。

## 试验顺序

1. **P45.1 Web 自定义元素**。以 [P23](implemented/p23-web-commands-and-react.md) 的控制器、命令与 React 包包装 `<wasmoffice-editor>`。属性只传简单配置，文件、资源、插件和回调通过属性对象传递。复用既有 open ShadowRoot。将工具栏、导航、属性、状态、操作区映射为原生插槽。检查挂载、移入其他容器、卸载与重复连接。宿主自绘直接用无 React 的 Web 入口。
2. **P45.2 框架消费**。普通 JS、Vue 和 Svelte 分别订阅快照和投影按钮。仅在证明有重复适配成本时增加薄封装。验证属性变化不重开未保存文件，实例之间事件、快捷键和主题隔离。
3. **P45.3 GPUI 候选**。先在一个受支持环境试单文档视口。后台 Rust 会话读取范围和生成不可变图像块，前台绘制选区、光标和拖动预览。使用 [P31](implemented/p31-viewport-interaction.md) 的几何，原生输入处理组合与候选位置。松手只发一条操作。再判断是否需要缩略图、工具栏和检查器。
4. **P45.4 Flutter 候选**。单独验证隔离线程持有原生会话，界面只接收可释放的图块和命中数据。覆盖触控手柄、长按、缩放、软键盘与底部面板。后台切换时取消过期工作并保护编辑。先确认原生库生命周期和目标设备，再进入产品实现。

## 验收与取舍

- Web 在 Chromium 中完成加载、中文输入、快捷键、插槽按钮、候选替换、取消离开和卸载。检查焦点、无障碍名称及无残留订阅。首屏只加载目标格式。
- 原生分支若获选，各自在具名设备上记录帧时间、丢帧、命中准确性、缩放后光标位置、内存和释放。与同文档核心结果核对一次编辑、撤销和保存重开。无设备证据不得宣称 120 Hz 或跨平台可用。
- 若需要复制排版、重算或编辑语义，先回到核心验证缺口。研究结论按客户端列为继续、调整或暂缓，写明依据。

## 研究结论与验证记录

| 客户端分支 | 位置 | 验证结果 | 结论 |
| --- | --- | --- | --- |
| `<wasmoffice-editor>`（Vanilla / Vue / Svelte） | `examples/client-adapters/web-element/` | Playwright Chromium `p45-client-adapters.spec.ts` **8/8 通过**（加载、中文输入、快捷键、插槽、候选替换、取消离开、DOM 移动、重连、多实例隔离及首屏单格式 `.wasm` 加载；注意嵌套 open Shadow DOM 中 Radix `hideOthers` 会给外层 `<main>` 添加 `aria-hidden`） | **继续**（可复用现有 React/UI，薄封装成本低） |
| GPUI 桌面原型 | `examples/client-adapters/gpui-host/` | 无头 Linux `cargo test` 及指标探针通过（`tileRenderMs=61.05`、`tileCount=12`、`zoomedCaretDeltaPx=0`；无 GPU 窗口） | **`defer`**（缺真实 GPU 窗口、IME 与 120 Hz 实机数据，保持隔离示例） |
| Flutter 移动/桌面原型 | `examples/client-adapters/flutter-host/` | 无头 Linux Dart isolate + 实链 `libwasmoffice_native.so` 测试 5/5 通过（含编辑→撤销→保存→重开对照；无移动端/GPU 设备） | **`defer`**（缺真机触控、软键盘与移动端打包证据，保持隔离示例） |

- 集成测试：`bun test tests/integration/p45-client-adapters.test.ts` 2/2 通过（20 断言）。
- 已修复问题：`examples/client-adapters/gpui-host/src/worker.rs` 补齐 `Format::Importer` 分支、修复 `reader_box` 借用生命周期并修正 PDF 页字段 `rotate`；`examples/client-adapters/flutter-host/test/flutter_host_test.dart` 修正字段 `rotate`；`test-lab/tools/server.ts` 支持 `/sdk-demo/dist/*.json`。
